unit Dashboard.Renderer;

interface

uses
  System.Types,
  System.UITypes,
  FMX.Types,
  FMX.Graphics,
  Dashboard.Model,
  Dashboard.ModelReference;

type
  TDashboardRenderer = class
  private
    FSnapshot: TUsageSnapshot;
    FScale: Single;
    FModelReferences: TArray<TModelReference>;
    procedure SetFont(const ACanvas: TCanvas; const ASize: Single; const ABold: Boolean = False);
    procedure Text(const ACanvas: TCanvas; const ARect: TRectF; const AText: string; const ASize: Single; const AColor: TAlphaColor;
      const ABold: Boolean = False; const AAlign: TTextAlign = TTextAlign.Leading; const AVertical: TTextAlign = TTextAlign.Center);
    procedure Box(const ACanvas: TCanvas; const ARect: TRectF; const AFill, AStroke: TAlphaColor; const ARadius: Single = 14);
    procedure DrawHeader(const ACanvas: TCanvas; const ARect: TRectF);
    procedure DrawKpi(const ACanvas: TCanvas; const ARect: TRectF; const ACaption, AValue, ADetail: string; const AAccent: Boolean = False; const ACodex: Boolean = False);
    procedure DrawChart(const ACanvas: TCanvas; const ARect: TRectF);
    procedure DrawModels(const ACanvas: TCanvas; const ARect: TRectF);
    procedure DrawServices(const ACanvas: TCanvas; const ARect: TRectF);
    procedure DrawModelReference(const ACanvas: TCanvas; const ARect: TRectF);
    procedure DrawLimits(const ACanvas: TCanvas; const ARect: TRectF);
    procedure DrawCodex(const ACanvas: TCanvas; const ARect: TRectF);
  public
    constructor Create(const ASnapshot: TUsageSnapshot);
    function SettingsHitRect(const ARect: TRectF): TRectF;
    function RefreshHitRect(const ARect: TRectF): TRectF;
    procedure Render(const ACanvas: TCanvas; const ARect: TRectF);
    procedure RenderCompanion(const ACanvas: TCanvas; const ARect: TRectF;
      const ARevealed: Boolean; const ASecondsRemaining: Integer);
  end;

implementation

uses
  Dashboard.CodexAuth,
  System.SysUtils,
  System.DateUtils,
  System.StrUtils,
  System.Math,
  Dashboard.DetailLayout;

const
  CBackground = TAlphaColor($FF06140F);
  CPanel = TAlphaColor($FF0B2018);
  CPanelAlt = TAlphaColor($FF0D261D);
  CBorder = TAlphaColor($FF214D3B);
  CText = TAlphaColor($FFF4FFF9);
  CMuted = TAlphaColor($FF83CDB1);
  CFaint = TAlphaColor($FF477C69);
  CGreen = TAlphaColor($FF70EDAF);
  CRequests = TAlphaColor($FF52CACE);
  CCodex = TAlphaColor($FFB6CE53);
  CCodexMuted = TAlphaColor($FFB4C688);
  CCodexPanel = TAlphaColor($FF192512);
  CCodexCard = TAlphaColor($FF111E0E);
  CCodexBorder = TAlphaColor($FF495E29);
  CCodexTrack = TAlphaColor($FF334423);
  CBlue = TAlphaColor($FF67C9F4);
  CWarning = TAlphaColor($FFFFD166);
  CWeekend = TAlphaColor($FF10251D);
  CForecast = TAlphaColor($FF102936);

function Clamp(const V, AMin, AMax: Single): Single;
begin
  Result := Max(AMin, Min(AMax, V));
end;

function RectInset(const R: TRectF; const X, Y: Single): TRectF;
begin
  Result := TRectF.Create(R.Left + X, R.Top + Y, R.Right - X, R.Bottom - Y);
end;

function GermanFormatSettings: TFormatSettings;
begin
  Result := TFormatSettings.Create;
  Result.DecimalSeparator := ',';
  Result.ThousandSeparator := '.';
end;

function FormatMoney(const V: Double; const Currency: string): string;
begin
  if SameText(Currency, 'EUR') then
    Result := FormatFloat('#,##0.00', V, GermanFormatSettings) + ' €'
  else
    Result := FormatFloat('#,##0.00', V, GermanFormatSettings) + ' $';
end;

function FormatLimitPercent(const V: Double): string;
begin
  if V >= 100 then
    Result := FormatFloat('0', V, GermanFormatSettings) + '%'
  else if V > 97 then
    Result := FormatFloat('0.00', V, GermanFormatSettings) + '%'
  else if V > 85 then
    Result := FormatFloat('0.0', V, GermanFormatSettings) + '%'
  else
    Result := FormatFloat('0', V, GermanFormatSettings) + '%';
end;

function CompactNumber(const V: Int64): string;
begin
  if Abs(V) >= 1000000000 then
    Result := FormatFloat('0.0', V / 1000000000, GermanFormatSettings) + ' Mrd.'
  else if Abs(V) >= 1000000 then
    Result := FormatFloat('0.0', V / 1000000, GermanFormatSettings) + ' Mio.'
  else if Abs(V) >= 1000 then
    Result := FormatFloat('0.0', V / 1000, GermanFormatSettings) + ' Tsd.'
  else
    Result := FormatFloat('0', V, GermanFormatSettings);
end;

function CompactValue(const V: Double; const UnitText: string): string;
begin
  if SameText(UnitText, 'B') then
  begin
    if V >= 1024 * 1024 * 1024 then
      Result := FormatFloat('0.0', V / (1024 * 1024 * 1024),
        GermanFormatSettings) + ' GiB'
    else if V >= 1024 * 1024 then
      Result := FormatFloat('0.0', V / (1024 * 1024),
        GermanFormatSettings) + ' MiB'
    else if V >= 1024 then
      Result := FormatFloat('0.0', V / 1024, GermanFormatSettings) + ' KiB'
    else
      Result := FormatFloat('0', V, GermanFormatSettings) + ' B';
  end
  else
  begin
    Result := CompactNumber(Trunc(V));
    if UnitText <> '' then
      Result := Result + ' ' + UnitText;
  end;
end;

function LimitColor(const Used: Double; const AStandard: TAlphaColor = CGreen): TAlphaColor;
begin
  if Used >= 90 then
    Result := TAlphaColor($FFFF7B72)
  else if Used >= 75 then
    Result := CWarning
  else
    Result := AStandard;
end;

{ TDashboardRenderer }

constructor TDashboardRenderer.Create(const ASnapshot: TUsageSnapshot);
begin
  inherited Create;
  FSnapshot := ASnapshot;
  FScale := 1;
  FModelReferences := GetModelReferences;
end;

function TDashboardRenderer.RefreshHitRect(const ARect: TRectF): TRectF;
var
  Scale, Margin: Single;
begin
  Scale := Clamp(Min(ARect.Width / 1920, ARect.Height / 1080), 0.62, 1.35);
  Margin := Clamp(ARect.Width * 0.019, 12, 36);
  Result := TRectF.Create(ARect.Right - Margin - 440 * Scale,
    ARect.Top + 10 * Scale, ARect.Right - Margin,
    ARect.Top + 83 * Scale);
end;

function TDashboardRenderer.SettingsHitRect(const ARect: TRectF): TRectF;
var
  Panel: TRectF;
  Scale: Single;
begin
  Panel := RefreshHitRect(ARect);
  Scale := Clamp(Min(ARect.Width / 1920, ARect.Height / 1080), 0.62, 1.35);
  Result := TRectF.Create(Panel.Right - 44 * Scale, Panel.Top + 2 * Scale,
    Panel.Right - 5 * Scale, Panel.Top + 38 * Scale);
end;

procedure TDashboardRenderer.SetFont(const ACanvas: TCanvas; const ASize: Single;
  const ABold: Boolean);
var
  ReadableSize: Single;
begin
  ReadableSize := ASize;
  if ASize <= 8 then
    ReadableSize := ASize + 3
  else if ASize <= 10 then
    ReadableSize := ASize + 2.5
  else if ASize <= 12 then
    ReadableSize := ASize + 2
  else if ASize <= 15 then
    ReadableSize := ASize + 1;
  ACanvas.Font.Family := 'Segoe UI';
  ACanvas.Font.Size := Max(9, ReadableSize * FScale);
  if ABold then
    ACanvas.Font.Style := [TFontStyle.fsBold]
  else
    ACanvas.Font.Style := [];
end;

procedure TDashboardRenderer.Text(const ACanvas: TCanvas; const ARect: TRectF;
  const AText: string; const ASize: Single; const AColor: TAlphaColor;
  const ABold: Boolean; const AAlign, AVertical: TTextAlign);
begin
  SetFont(ACanvas, ASize, ABold);
  ACanvas.Fill.Kind := TBrushKind.Solid;
  ACanvas.Fill.Color := AColor;
  ACanvas.FillText(ARect, AText, False, 1, [], AAlign, AVertical);
end;

procedure TDashboardRenderer.Box(const ACanvas: TCanvas; const ARect: TRectF;
  const AFill, AStroke: TAlphaColor; const ARadius: Single);
begin
  ACanvas.Fill.Kind := TBrushKind.Solid;
  ACanvas.Fill.Color := AFill;
  ACanvas.FillRect(ARect, ARadius * FScale, ARadius * FScale, AllCorners, 1);
  if AStroke <> 0 then
  begin
    ACanvas.Stroke.Kind := TBrushKind.Solid;
    ACanvas.Stroke.Color := AStroke;
    ACanvas.Stroke.Thickness := Max(1, FScale);
    ACanvas.Stroke.Dash := TStrokeDash.Solid;
    ACanvas.DrawRect(ARect, ARadius * FScale, ARadius * FScale, AllCorners, 1);
  end;
end;

procedure TDashboardRenderer.DrawHeader(const ACanvas: TCanvas;
  const ARect: TRectF);
var
  Status, Stamp: string;
  Dot, StatusPanel: TRectF;
begin
  StatusPanel := TRectF.Create(ARect.Right - 440 * FScale,
    ARect.Top - 5 * FScale, ARect.Right, ARect.Top + 68 * FScale);
  Box(ACanvas, StatusPanel, CPanel, CBorder, 10);
  Text(ACanvas, TRectF.Create(ARect.Left, ARect.Top, ARect.Right,
    ARect.Top + 22 * FScale), 'LIVE · API PLATFORM', 12, CGreen, True);
  Text(ACanvas, TRectF.Create(ARect.Left, ARect.Top + 18 * FScale,
    ARect.Right, ARect.Bottom), 'OpenAI Nutzung', 38, CText, True,
    TTextAlign.Leading, TTextAlign.Leading);
  Status := FSnapshot.StatusText;
  if Status = '' then
    Status := 'Warte auf Daten';
  Dot := TRectF.Create(ARect.Right - 420 * FScale, ARect.Top + 5 * FScale,
    ARect.Right - 410 * FScale, ARect.Top + 15 * FScale);
  ACanvas.Fill.Color := LimitColor(IfThen(SameText(Status, 'Aktuell'), 0, 80));
  ACanvas.FillEllipse(Dot, 1);
  Text(ACanvas, TRectF.Create(Dot.Right + 5 * FScale, ARect.Top,
    StatusPanel.Right - 52 * FScale, ARect.Top + 22 * FScale), Status + ' ↻', 12, CText, True,
    TTextAlign.Leading);
  Text(ACanvas, TRectF.Create(StatusPanel.Right - 44 * FScale, StatusPanel.Top + 2 * FScale,
    StatusPanel.Right - 5 * FScale, StatusPanel.Top + 38 * FScale), '⚙', 18, CMuted, False, TTextAlign.Center);
  if FSnapshot.LastUpdated > 0 then
    Stamp := 'Stand ' + FormatDateTime('dd.mm.yyyy, hh:nn:ss', FSnapshot.LastUpdated)
  else
    Stamp := 'Noch nicht aktualisiert';
  Text(ACanvas, TRectF.Create(ARect.Right - 360 * FScale,
    ARect.Top + 22 * FScale, StatusPanel.Right - 20 * FScale, ARect.Top + 44 * FScale),
    Stamp, 10, CMuted, False, TTextAlign.Trailing);
  Text(ACanvas, TRectF.Create(ARect.Right - 420 * FScale,
    ARect.Top + 43 * FScale, StatusPanel.Right - 20 * FScale, ARect.Top + 64 * FScale),
    FSnapshot.OrganizationId, 10, CMuted, False, TTextAlign.Trailing);
end;

procedure TDashboardRenderer.DrawKpi(const ACanvas: TCanvas; const ARect: TRectF;
  const ACaption, AValue, ADetail: string; const AAccent, ACodex: Boolean);
var
  FillColor, BorderColor, CaptionColor, ValueColor: TAlphaColor;
begin
  CaptionColor := CMuted;
  ValueColor := CText;
  if ACodex then
  begin
    FillColor := CCodexCard;
    BorderColor := CCodexBorder;
    CaptionColor := CCodexMuted;
    ValueColor := CCodex;
  end
  else if AAccent then
  begin
    FillColor := TAlphaColor($FF0C2A20);
    BorderColor := TAlphaColor($FF2A7E5A);
  end
  else
  begin
    FillColor := CPanel;
    BorderColor := CBorder;
  end;
  Box(ACanvas, ARect, FillColor, BorderColor);
  Text(ACanvas, TRectF.Create(ARect.Left + 18 * FScale, ARect.Top + 10 * FScale,
    ARect.Right - 12 * FScale, ARect.Top + 36 * FScale), ACaption, 12, CaptionColor);
  Text(ACanvas, TRectF.Create(ARect.Left + 18 * FScale, ARect.Top + 35 * FScale,
    ARect.Right - 12 * FScale, ARect.Bottom - 23 * FScale), AValue, 31, ValueColor, True,
    TTextAlign.Leading, TTextAlign.Center);
  Text(ACanvas, TRectF.Create(ARect.Left + 18 * FScale, ARect.Bottom - 27 * FScale,
    ARect.Right - 12 * FScale, ARect.Bottom - 7 * FScale), ADetail, 9, CaptionColor);
end;

procedure TDashboardRenderer.DrawChart(const ACanvas: TCanvas; const ARect: TRectF);
var
  Plot, HeaderRect, Cell, BarRect, LabelRect: TRectF;
  Actual: TArray<TDailyChartDay>;
  I, J, N, TrendIndex: Integer;
  ActualWidth, ForecastWidth, CellWidth, X, Y, BarMax, LineMax, Running, LimitY: Double;
  UsedPct, TrendStart, TrendEnd, RequestMax, GraphTop, GraphBottom, GraphHeight: Double;
  DayValue, PointPeriodStart, PreviousPeriodStart: TDateTime;
  PreviousPoint, Point: TPointF;
  HasPrevious, FirstForecast, NewPeriodSeen: Boolean;
  LimitText: string;
  CodexMax: Int64;
  LegendX, LegendY, RowH, ResetWidth: Single;
  ShowCodex: Boolean;

  procedure Legend(const ACaption: string; const AColor: TAlphaColor);
  var
    W: Single;
  begin
    SetFont(ACanvas, 9);
    W := ACanvas.TextWidth(ACaption) + 4 * FScale;
    if LegendX + W > ARect.Right - 15 * FScale then
    begin
      LegendX := ARect.Left + 18 * FScale;
      LegendY := LegendY + 20 * FScale;
    end;
    Text(ACanvas, TRectF.Create(LegendX, LegendY, LegendX + W, LegendY + 20 * FScale),
      ACaption, 9, AColor);
    LegendX := LegendX + W + 22 * FScale;
  end;

  function DailyLabel(const AValue: Int64): string;
  begin
    Result := CompactNumber(AValue);
    SetFont(ACanvas, 8);
    if ACanvas.TextWidth(Result) > CellWidth - 2 then
    begin
      Result := StringReplace(Result, ' Tsd.', 'k', []);
      Result := StringReplace(Result, ' Mio.', 'M', []);
      Result := StringReplace(Result, ' Mrd.', 'G', []);
    end;
  end;

begin
  Box(ACanvas, ARect, CPanel, CBorder);
  HeaderRect := TRectF.Create(ARect.Left + 16 * FScale, ARect.Top + 8 * FScale, ARect.Right - 16 * FScale, ARect.Top + 43 * FScale);
  Actual := FSnapshot.GetDailyChartDays(14);
  N := Length(Actual);
  ShowCodex := False;
  CodexMax := 1;
  for I := 0 to N - 1 do
    if Actual[I].HasCodexData then
    begin
      ShowCodex := True;
      CodexMax := Max(CodexMax, Actual[I].CodexTokens);
    end;
  Text(ACanvas, HeaderRect, 'Nutzung · 14 Tage + 4-Wochen-Prognose', 15, CText, True);
  LegendX := ARect.Left + 18 * FScale;
  LegendY := ARect.Top + 41 * FScale;
  Legend('API-Kosten (' + FSnapshot.Currency + ')', CGreen);
  Legend('API-Anfragen', CRequests);
  if ShowCodex then Legend('Codex-Tokens', CCodex);
  Legend('Kosten summiert', CText);
  Legend('Trend & Prognose', CBlue);
  Legend('Je Reihe eigene Skala · API in UTC', CMuted);
  Plot := TRectF.Create(ARect.Left + 18 * FScale, LegendY + 29 * FScale, ARect.Right - 18 * FScale, ARect.Bottom - 22 * FScale);
  if (Plot.Width < 100) or (Plot.Height < 80) then
    Exit;
  if N = 0 then
  begin
    Text(ACanvas, Plot, 'Noch keine Kosten- oder Nutzungsdaten', 13, CMuted, False, TTextAlign.Center);
    Exit;
  end;
  ActualWidth := Plot.Width * 0.81;
  ForecastWidth := Plot.Width - ActualWidth;
  CellWidth := ActualWidth / N;
  BarMax := 0.01;
  RequestMax := 1;
  for I := 0 to N - 1 do
  begin
    BarMax := Max(BarMax, Actual[I].Amount);
    if Actual[I].HasRequestData then
      RequestMax := Max(RequestMax, Actual[I].Requests);
  end;
  RowH := Max(12, 20 * FScale);
  GraphTop := Plot.Top + (2 + Ord(ShowCodex)) * RowH + 7 * FScale;
  GraphBottom := Plot.Bottom - 25 * FScale;
  GraphHeight := Max(1, GraphBottom - GraphTop);
  { Keep the actual and forecast scale independent of the spending limit. }
  LineMax := FSnapshot.PeriodCost;
  for I := 0 to High(FSnapshot.Forecast) do
    LineMax := Max(LineMax, FSnapshot.Forecast[I].Cumulative);
  { Include the preceding billing period when it is still visible. }
  Running := 0;
  PreviousPeriodStart := 0;
  for I := 0 to High(FSnapshot.DailyCosts) do
  begin
    PointPeriodStart := FSnapshot.PeriodStart;
    while FSnapshot.DailyCosts[I].Day < PointPeriodStart do
      PointPeriodStart := IncMonth(PointPeriodStart, -1);
    while FSnapshot.DailyCosts[I].Day >= IncMonth(PointPeriodStart, 1) do
      PointPeriodStart := IncMonth(PointPeriodStart, 1);
    if (PreviousPeriodStart = 0) or not SameDate(PointPeriodStart, PreviousPeriodStart) then
      Running := 0;
    Running := Running + FSnapshot.DailyCosts[I].Amount;
    LineMax := Max(LineMax, Running);
    PreviousPeriodStart := PointPeriodStart;
  end;
  LineMax := Max(1, LineMax * 1.12);

  { Background bands: weekends only, as requested. }
  for I := 0 to N - 1 do
  begin
    Cell := TRectF.Create(Plot.Left + I * CellWidth, Plot.Top, Plot.Left + (I + 1) * CellWidth - 2 * FScale, Plot.Bottom);
    if DayOfTheWeek(Actual[I].Day) >= 6 then
    begin
      ACanvas.Fill.Color := CWeekend;
      ACanvas.FillRect(Cell, 1);
    end;
  end;
  ACanvas.Fill.Color := CForecast;
  ACanvas.FillRect(TRectF.Create(Plot.Left + ActualWidth, Plot.Top, Plot.Right, Plot.Bottom), 0.55);
  ACanvas.Stroke.Color := CBorder;
  ACanvas.Stroke.Thickness := Max(1, FScale);
  ACanvas.Stroke.Dash := TStrokeDash.Dot;
  ACanvas.DrawLine(TPointF.Create(Plot.Left + ActualWidth, Plot.Top), TPointF.Create(Plot.Left + ActualWidth, Plot.Bottom), 1);

  { Each series has its own scale and uses the reported calendar date. }
  for I := 0 to N - 1 do
  begin
    X := Plot.Left + I * CellWidth;
    Y := GraphBottom - GraphHeight * (Actual[I].Amount / BarMax);
    BarRect := TRectF.Create(X + CellWidth * 0.10, Y, X + CellWidth * 0.52, GraphBottom);
    ACanvas.Fill.Color := CGreen;
    if Actual[I].Amount > 0 then
      ACanvas.FillRect(BarRect, 5 * FScale, 5 * FScale, [TCorner.TopLeft, TCorner.TopRight], 0.88);
    if Actual[I].HasRequestData then
    begin
      Y := GraphBottom - GraphHeight * (Actual[I].Requests / RequestMax);
      BarRect := TRectF.Create(X + CellWidth * 0.60, Y, X + CellWidth * 0.71, GraphBottom);
      ACanvas.Fill.Color := CRequests;
      if Actual[I].Requests > 0 then
        ACanvas.FillRect(BarRect, 2 * FScale, 2 * FScale, [TCorner.TopLeft, TCorner.TopRight], 0.95);
      LimitText := DailyLabel(Actual[I].Requests);
    end
    else
      LimitText := '–';
    Text(ACanvas, TRectF.Create(X, Plot.Top + RowH, X + CellWidth, Plot.Top + 2 * RowH),
      LimitText, 8, CRequests, False, TTextAlign.Center);
    if ShowCodex then
    begin
      if Actual[I].HasCodexData then
      begin
        Y := GraphBottom - GraphHeight * (Actual[I].CodexTokens / CodexMax);
        BarRect := TRectF.Create(X + CellWidth * 0.79, Y, X + CellWidth * 0.90, GraphBottom);
        ACanvas.Fill.Color := CCodex;
        if Actual[I].CodexTokens > 0 then
          ACanvas.FillRect(BarRect, 2 * FScale, 2 * FScale, [TCorner.TopLeft, TCorner.TopRight], 1);
        LimitText := DailyLabel(Actual[I].CodexTokens);
      end
      else
        LimitText := '–';
      Text(ACanvas, TRectF.Create(X, Plot.Top + 2 * RowH, X + CellWidth, Plot.Top + 3 * RowH),
        LimitText, 8, CCodex, False, TTextAlign.Center);
    end;
    if Actual[I].HasCostData or (Actual[I].Amount <> 0) then
      Text(ACanvas, TRectF.Create(X, Plot.Top, X + CellWidth, Plot.Top + RowH), FormatFloat('0.00', Actual[I].Amount, GermanFormatSettings),
        8, CGreen, False, TTextAlign.Center)
    else
      Text(ACanvas, TRectF.Create(X, Plot.Top, X + CellWidth, Plot.Top + RowH), '–', 8, CGreen, False, TTextAlign.Center);
    LabelRect := TRectF.Create(X, Plot.Bottom - 22 * FScale, X + CellWidth, Plot.Bottom);
    Text(ACanvas, LabelRect, FormatDateTime('dd.mm.', Actual[I].Day), 8, CMuted, False, TTextAlign.Center);
  end;

  { Spending limit. }
  if FSnapshot.SpendingLimit > 0 then
  begin
    { A limit above the plotted value range stays visible at the top without changing the scale used by the actual and forecast lines. }
    LimitY := Max(GraphTop, GraphBottom - GraphHeight * (FSnapshot.SpendingLimit / LineMax));
    ACanvas.Stroke.Color := CWarning;
    ACanvas.Stroke.Thickness := Max(1, 1.4 * FScale);
    ACanvas.Stroke.Dash := TStrokeDash.Dash;
    ACanvas.DrawLine(TPointF.Create(Plot.Left, LimitY), TPointF.Create(Plot.Right, LimitY), 0.82);
    UsedPct := 100 * FSnapshot.PeriodCost / FSnapshot.SpendingLimit;
    LimitText := Format('Limit %s · %.0f%%', [FormatMoney(FSnapshot.SpendingLimit, FSnapshot.Currency), UsedPct]);
    SetFont(ACanvas, 9, True);
    LabelRect := TRectF.Create(Plot.Left, LimitY + 2 * FScale,
      Plot.Left + ACanvas.TextWidth(LimitText) + 10 * FScale, LimitY + 21 * FScale);
    if LabelRect.Bottom > GraphBottom then
      LabelRect.Offset(0, -23 * FScale);
    ACanvas.Fill.Color := CPanel;
    ACanvas.FillRect(LabelRect, 0.94);
    Text(ACanvas, LabelRect, LimitText, 9, CWarning, True, TTextAlign.Center);
  end;

  { Cumulative actual line, resetting at the configured billing boundary. }
  TrendIndex := -1;
  PreviousPeriodStart := 0;
  HasPrevious := False;
  ACanvas.Stroke.Color := CText;
  ACanvas.Stroke.Thickness := Max(1.5, 2.2 * FScale);
  ACanvas.Stroke.Dash := TStrokeDash.Solid;
  for I := 0 to N - 1 do
  begin
    DayValue := Actual[I].Day;
    PointPeriodStart := FSnapshot.PeriodStart;
    while DayValue < PointPeriodStart do
      PointPeriodStart := IncMonth(PointPeriodStart, -1);
    while DayValue >= IncMonth(PointPeriodStart, 1) do
      PointPeriodStart := IncMonth(PointPeriodStart, 1);
    Running := 0;
    for J := 0 to High(FSnapshot.DailyCosts) do
      if (FSnapshot.DailyCosts[J].Day >= PointPeriodStart) and (FSnapshot.DailyCosts[J].Day <= DayValue)
        and (FSnapshot.DailyCosts[J].Day < IncMonth(PointPeriodStart, 1))
      then
        Running := Running + FSnapshot.DailyCosts[J].Amount;
    if (PreviousPeriodStart <> 0) and not SameDate(PointPeriodStart, PreviousPeriodStart) then
      HasPrevious := False;
    Point.X := Plot.Left + (I + 0.5) * CellWidth;
    Point.Y := GraphBottom - GraphHeight * (Running / LineMax);
    if HasPrevious then
      ACanvas.DrawLine(PreviousPoint, Point, 1);
    ACanvas.Fill.Color := CText;
    ACanvas.FillEllipse(TRectF.Create(Point.X - 2.5 * FScale, Point.Y - 2.5 * FScale, Point.X + 2.5 * FScale, Point.Y + 2.5 * FScale), 1);
    PreviousPoint := Point;
    HasPrevious := True;
    PreviousPeriodStart := PointPeriodStart;
    if (TrendIndex < 0) and (DayValue >= FSnapshot.PeriodStart) then
      TrendIndex := I;
  end;

  { Least-squares trend in the background. }
  if TrendIndex >= 0 then
  begin
    TrendStart := FSnapshot.ForecastDailyRate * Max(0, DaysBetween(Actual[TrendIndex].Day, FSnapshot.PeriodStart));
    TrendEnd := FSnapshot.ForecastDailyRate * Max(0, DaysBetween(Actual[N - 1].Day, FSnapshot.PeriodStart));
    ACanvas.Stroke.Color := CBlue;
    ACanvas.Stroke.Thickness := Max(1, 1.3 * FScale);
    ACanvas.Stroke.Dash := TStrokeDash.Dash;
    ACanvas.DrawLine(TPointF.Create(Plot.Left + (TrendIndex + 0.5) * CellWidth, GraphBottom - GraphHeight * TrendStart / LineMax),
      TPointF.Create(Plot.Left + ActualWidth - CellWidth * 0.5, GraphBottom - GraphHeight * TrendEnd / LineMax), 0.65);
  end;

  { Four compact future slots, each representing one week. }
  FirstForecast := True;
  NewPeriodSeen := False;
  ACanvas.Stroke.Color := CBlue;
  ACanvas.Stroke.Thickness := Max(1.5, 2 * FScale);
  ACanvas.Stroke.Dash := TStrokeDash.Dot;
  for I := 0 to High(FSnapshot.Forecast) do
  begin
    X := Plot.Left + ActualWidth + ForecastWidth * (I + 0.5) / Max(1, Length(FSnapshot.Forecast));
    Y := GraphBottom - GraphHeight *
      (FSnapshot.Forecast[I].Cumulative / LineMax);
    Point := TPointF.Create(X, Y);
    if FSnapshot.Forecast[I].StartsNewPeriod and not NewPeriodSeen then
    begin
      NewPeriodSeen := True;
      ACanvas.Stroke.Color := CFaint;
      ACanvas.DrawLine(TPointF.Create(X - ForecastWidth * 0.08, Plot.Top), TPointF.Create(X - ForecastWidth * 0.08, Plot.Bottom - 25 * FScale), 0.8);
      ResetWidth := Min(150 * FScale, ForecastWidth);
      LabelRect.Left := Clamp(X - ResetWidth / 2, Plot.Right - ForecastWidth, Plot.Right - ResetWidth);
      LabelRect.Right := LabelRect.Left + ResetWidth;
      LabelRect.Top := Plot.Top + RowH;
      LabelRect.Bottom := Plot.Top + 2 * RowH;
      Text(ACanvas, LabelRect, 'Abrechnung → 0',
        8, CMuted, False, TTextAlign.Center);
      ACanvas.Stroke.Color := CBlue;
      FirstForecast := True;
    end;
    if FirstForecast then
    begin
      if not FSnapshot.Forecast[I].StartsNewPeriod and HasPrevious then
        ACanvas.DrawLine(PreviousPoint, Point, 1);
      FirstForecast := False;
    end
    else
      ACanvas.DrawLine(PreviousPoint, Point, 1);
    ACanvas.Fill.Color := CBlue;
    ACanvas.FillEllipse(TRectF.Create(X - 4 * FScale, Y - 4 * FScale, X + 4 * FScale, Y + 4 * FScale), 1);
    Text(ACanvas, TRectF.Create(X - ForecastWidth * 0.12, Plot.Top + 3 * FScale, X + ForecastWidth * 0.12,
      Plot.Top + 21 * FScale), FormatMoney(FSnapshot.Forecast[I].Cumulative, FSnapshot.Currency), 8, CBlue, True, TTextAlign.Center);
    Text(ACanvas, TRectF.Create(X - ForecastWidth * 0.12, Plot.Bottom - 22 * FScale, X + ForecastWidth * 0.12, Plot.Bottom),
      '+' + IntToStr((I + 1) * 7) + ' T', 8, CMuted, False, TTextAlign.Center);
    PreviousPoint := Point;
  end;
end;

procedure TDashboardRenderer.DrawModels(const ACanvas: TCanvas; const ARect: TRectF);
var
  I, ModelIndex, Count, Col, RowIndex: Integer;
  Gap, CellW, CellH, X, Y, ModelFontSize: Single;
  Card, NameRect, RequestRect, TokenRect: TRectF;

  function FitModelName(const AValue: string; const AWidth, AFontSize: Single): string;
  var
    LeftCount, RightCount: Integer;
  begin
    Result := AValue;
    SetFont(ACanvas, AFontSize, True);
    if ACanvas.TextWidth(Result) <= AWidth then
      Exit;
    LeftCount := (Length(AValue) + 1) div 2;
    RightCount := Length(AValue) - LeftCount;
    while LeftCount + RightCount > 5 do
    begin
      Result := Copy(AValue, 1, LeftCount) + '…' + Copy(AValue, Length(AValue) - RightCount + 1, RightCount);
      if ACanvas.TextWidth(Result) <= AWidth then
        Exit;
      if LeftCount > RightCount then
        Dec(LeftCount)
      else
        Dec(RightCount);
    end;
    Result := Copy(AValue, 1, LeftCount) + '…' + Copy(AValue, Length(AValue) - RightCount + 1, RightCount);
  end;

begin
  Box(ACanvas, ARect, CPanel, CBorder);
  Text(ACanvas, TRectF.Create(ARect.Left + 15 * FScale, ARect.Top + 7 * FScale, ARect.Right - 12 * FScale, ARect.Top + 36 * FScale),
    'Top API-Modelle · letzte 7 Tage  ›', 15, CText, True);
  Count := Min(5, Length(FSnapshot.Models));
  Gap := 7 * FScale;
  CellW := (ARect.Width - 30 * FScale - 2 * Gap) / 3;
  CellH := (ARect.Height - 51 * FScale - Gap) / 2;
  if (CellW <= 20) or (CellH <= 20) then
    Exit;

  { Stable 2x3 grid: one legend card followed by up to five model cards. }
  for I := 0 to 5 do
  begin
    Col := I mod 3;
    RowIndex := I div 3;
    X := ARect.Left + 15 * FScale + Col * (CellW + Gap);
    Y := ARect.Top + 41 * FScale + RowIndex * (CellH + Gap);
    Card := TRectF.Create(X, Y, X + CellW, Y + CellH);
    if I = 0 then
      Box(ACanvas, Card, CPanelAlt, CBorder, 9)
    else
      Box(ACanvas, Card, TAlphaColor($FF081B14), CBorder, 9);

    NameRect := TRectF.Create(Card.Left + 8 * FScale,
      Card.Top + 4 * FScale, Card.Right - 8 * FScale,
      Card.Top + CellH * 0.36);
    RequestRect := TRectF.Create(Card.Left + 8 * FScale,
      Card.Top + CellH * 0.36, Card.Right - 8 * FScale,
      Card.Top + CellH * 0.68);
    TokenRect := TRectF.Create(Card.Left + 8 * FScale,
      Card.Top + CellH * 0.68, Card.Right - 8 * FScale,
      Card.Bottom - 3 * FScale);

    if I = 0 then
    begin
      Text(ACanvas, NameRect, 'Modell', 9, CMuted, True, TTextAlign.Center);
      Text(ACanvas, RequestRect, 'Anfragen', 9, CMuted, False, TTextAlign.Center);
      Text(ACanvas, TokenRect, 'Tokens', 9, CMuted, False, TTextAlign.Center);
      Continue;
    end;

    ModelIndex := I - 1;
    if ModelIndex < Count then
    begin
      if Length(FSnapshot.Models[ModelIndex].Model) > 24 then
        ModelFontSize := 12
      else
        ModelFontSize := 13.5;
      Text(ACanvas, NameRect, FitModelName(FSnapshot.Models[ModelIndex].Model, NameRect.Width, ModelFontSize), ModelFontSize, CText, True, TTextAlign.Center);
      Text(ACanvas, RequestRect, CompactNumber(FSnapshot.Models[ModelIndex].Requests), 25.2, CRequests, True, TTextAlign.Center);
      Text(ACanvas, TokenRect, CompactNumber(FSnapshot.Models[ModelIndex].Tokens), 21, CGreen, True, TTextAlign.Center);
    end
    else
      Text(ACanvas, Card, '–', 13, CFaint, False, TTextAlign.Center);
  end;
end;

procedure TDashboardRenderer.DrawServices(const ACanvas: TCanvas; const ARect: TRectF);
var
  I, Count, Col, RowIndex, Cols, Rows, HiddenUsed: Integer;
  Gap, CellW, CellH, X, Y, ValueFontSize, MeasuredWidth, FooterH: Single;
  R, NameRect, ValueRect, DetailRect: TRectF;
  ValueText, Detail: string;
  Services: TArray<TServiceUsage>;
begin
  Box(ACanvas, ARect, CPanel, CBorder);
  Text(ACanvas, TRectF.Create(ARect.Left + 15 * FScale, ARect.Top + 7 * FScale, ARect.Right - 12 * FScale, ARect.Top + 38 * FScale), 'Weitere API-Dienste  ›', 15, CText, True);
  Services := FSnapshot.GetServicesByUsage;
  Count := Min(6, Length(Services));
  if Count = 0 then
  begin
    Text(ACanvas, RectInset(ARect, 15 * FScale, 45 * FScale), 'Noch keine Zusatzdaten', 11, CMuted, False, TTextAlign.Center);
    Exit;
  end;
  FooterH := 0;
  if Length(Services) > Count then
    FooterH := 22 * FScale;
  Cols := 2;
  Rows := Ceil(Count / Cols);
  Gap := 7 * FScale;
  CellW := (ARect.Width - 30 * FScale - Gap * (Cols - 1)) / Cols;
  CellH := (ARect.Height - 49 * FScale - FooterH - Gap * (Rows - 1)) / Rows;
  if (CellW <= 0) or (CellH <= 0) then
    Exit;
  for I := 0 to Count - 1 do
  begin
    Col := I mod Cols;
    RowIndex := I div Cols;
    X := ARect.Left + 15 * FScale + Col * (CellW + Gap);
    Y := ARect.Top + 41 * FScale + RowIndex * (CellH + Gap);
    R := TRectF.Create(X, Y, X + CellW, Y + CellH);
    Box(ACanvas, R, TAlphaColor($FF081B14), CBorder, 9);
    NameRect := TRectF.Create(R.Left + 10 * FScale, R.Top + 8 * FScale, R.Right - 10 * FScale, R.Top + 36 * FScale);
    ValueRect := TRectF.Create(R.Left + 10 * FScale, R.Top + 34 * FScale, R.Right - 10 * FScale, R.Bottom - 28 * FScale);
    DetailRect := TRectF.Create(R.Left + 10 * FScale, R.Bottom - 28 * FScale, R.Right - 10 * FScale, R.Bottom - 6 * FScale);
    Text(ACanvas, NameRect, Services[I].Name, 12, CMuted);
    if Services[I].Available then
      ValueText := CompactValue(Services[I].Value, Services[I].UnitText)
    else
      ValueText := '–';
    ValueFontSize := 31;
    SetFont(ACanvas, ValueFontSize, True);
    MeasuredWidth := ACanvas.TextWidth(ValueText);
    if (MeasuredWidth > 0) and (MeasuredWidth > ValueRect.Width) then
      ValueFontSize := Max(20, ValueFontSize * ValueRect.Width / MeasuredWidth);
    Text(ACanvas, ValueRect, ValueText, ValueFontSize, CText, True);
    if Services[I].Available then
      Detail := CompactNumber(Services[I].Requests) + ' Anfragen'
    else
      Detail := 'nicht verfügbar';
    Text(ACanvas, DetailRect, Detail, 9, CMuted);
  end;
  if FooterH > 0 then
  begin
    HiddenUsed := 0;
    for I := Count to High(Services) do
      if Services[I].Available and ((Services[I].Requests > 0) or (Services[I].Value > 0)) then
        Inc(HiddenUsed);
    Detail := Format('+%d weitere Dienste', [Length(Services) - Count]);
    if HiddenUsed > 0 then
      Detail := Detail + Format(' (%d mit Nutzung)', [HiddenUsed]);
    Text(ACanvas, TRectF.Create(ARect.Left + 15 * FScale, ARect.Bottom - FooterH,
      ARect.Right - 12 * FScale, ARect.Bottom - 2 * FScale), Detail, 8, CMuted);
  end;
end;

procedure TDashboardRenderer.DrawModelReference(const ACanvas: TCanvas; const ARect: TRectF);
var
  I, Count: Integer;
  RowH, BodyTop, BodyBottom, Y, NameSize, FooterTop: Single;
  NameRect, InputRect, OutputRect, IndexRect: TRectF;
  Score, Detail: string;
begin
  Box(ACanvas, ARect, CPanel, CBorder);
  Text(ACanvas, TRectF.Create(ARect.Left + 12 * FScale, ARect.Top + 7 * FScale,
    ARect.Right - 10 * FScale, ARect.Top + 35 * FScale), 'Preisvergleich  ›', 15, CText, True);
  NameRect := TRectF.Create(ARect.Left + 12 * FScale, ARect.Top + 34 * FScale,
    ARect.Right - 10 * FScale, ARect.Top + 55 * FScale);
  InputRect := TRectF.Create(NameRect.Left, NameRect.Top,
    NameRect.Left + NameRect.Width * 0.38, NameRect.Bottom);
  OutputRect := TRectF.Create(InputRect.Right, NameRect.Top,
    NameRect.Left + NameRect.Width * 0.78, NameRect.Bottom);
  IndexRect := TRectF.Create(OutputRect.Right, NameRect.Top, NameRect.Right, NameRect.Bottom);
  Text(ACanvas, InputRect, 'Eingabe', 9, CMuted);
  Text(ACanvas, OutputRect, 'Ausgabe', 9, CMuted);
  Text(ACanvas, IndexRect, 'Index', 9, CMuted, False, TTextAlign.Trailing);
  BodyTop := ARect.Top + 63 * FScale;
  FooterTop := ARect.Bottom - 96 * FScale;
  BodyBottom := FooterTop - 5 * FScale;
  RowH := 66 * FScale;
  Count := Min(Length(FModelReferences), Max(0, Floor((BodyBottom - BodyTop) / RowH)));
  for I := 0 to Count - 1 do
  begin
    Y := BodyTop + I * RowH;
    NameRect := TRectF.Create(ARect.Left + 12 * FScale, Y,
      ARect.Right - 10 * FScale, Y + 33 * FScale);
    NameSize := 25.2; // Same hierarchy as the request value in Top API Models.
    repeat
      SetFont(ACanvas, NameSize, True);
      if (ACanvas.TextWidth(FModelReferences[I].Name) <= NameRect.Width) or (NameSize <= 12) then
        Break;
      NameSize := NameSize - 0.5;
    until False;
    Text(ACanvas, NameRect, FModelReferences[I].Name, NameSize, CText, True);
    InputRect.Top := Y + 33 * FScale;
    InputRect.Bottom := Y + 56 * FScale;
    OutputRect.Top := InputRect.Top;
    OutputRect.Bottom := InputRect.Bottom;
    IndexRect.Top := InputRect.Top;
    IndexRect.Bottom := InputRect.Bottom;
    if FModelReferences[I].PriceAvailable then
    begin
      Text(ACanvas, InputRect, FormatMoney(FModelReferences[I].InputPerMillion, 'USD'), 13.5, CGreen);
      Text(ACanvas, OutputRect, FormatMoney(FModelReferences[I].OutputPerMillion, 'USD'), 13.5, CGreen);
    end
    else
    begin
      Text(ACanvas, InputRect, '–', 13.5, CMuted);
      Text(ACanvas, OutputRect, '–', 13.5, CMuted);
    end;
    if FModelReferences[I].Intelligence >= 0 then
      Score := IntToStr(FModelReferences[I].Intelligence)
    else
      Score := '–';
    Text(ACanvas, IndexRect, Score, 13.5, CBlue, True, TTextAlign.Trailing);
  end;
  Detail := ModelReferenceIndex;
  if Count < Length(FModelReferences) then
    Detail := Detail + Format(' · +%d', [Length(FModelReferences) - Count]);
  Text(ACanvas, TRectF.Create(ARect.Left + 12 * FScale, FooterTop,
    ARect.Right - 10 * FScale, FooterTop + 18 * FScale), Detail, 8, CMuted);
  Text(ACanvas, TRectF.Create(ARect.Left + 12 * FScale, FooterTop + 18 * FScale,
    ARect.Right - 10 * FScale, FooterTop + 36 * FScale), 'USD je 1 Mio. Tokens', 8, CMuted);
  Text(ACanvas, TRectF.Create(ARect.Left + 12 * FScale, FooterTop + 36 * FScale,
    ARect.Right - 10 * FScale, FooterTop + 54 * FScale), 'Standard · ohne Cache', 8, CMuted);
  Text(ACanvas, TRectF.Create(ARect.Left + 12 * FScale, FooterTop + 54 * FScale,
    ARect.Right - 10 * FScale, FooterTop + 72 * FScale), 'OpenAI / artificialanalysis.ai', 8, CMuted);
  Text(ACanvas, TRectF.Create(ARect.Left + 12 * FScale, FooterTop + 72 * FScale,
    ARect.Right - 10 * FScale, FooterTop + 90 * FScale), 'Preise ' + FormatDateTime('dd.mm.yyyy', FSnapshot.PriceCatalog.UpdatedAt), 8, CMuted);
end;

procedure TDashboardRenderer.DrawLimits(const ACanvas: TCanvas; const ARect: TRectF);
var
  Count, I, Cards: Integer;
  Gap, CardW, X, Pct: Single;
  R, Track, Fill: TRectF;
  ResetText, NameText, CreditText, BalanceText: string;
  IsCodex: Boolean;
  NormalColor, DetailColor: TAlphaColor;
begin
  Box(ACanvas, ARect, CPanel, CBorder);
  Text(ACanvas, TRectF.Create(ARect.Left + 15 * FScale, ARect.Top + 5 * FScale,
    ARect.Right - 12 * FScale, ARect.Top + 34 * FScale), 'Limits · Prozentverbrauch', 15, CText, True);
  Count := Min(4, Length(FSnapshot.RateLimits));
  Cards := Max(1, Count + Ord(FSnapshot.SpendingLimit > 0));
  Cards := Min(4, Cards);
  Gap := 8 * FScale;
  CardW := (ARect.Width - 30 * FScale - Gap * (Cards - 1)) / Cards;
  I := 0;
  if (FSnapshot.SpendingLimit > 0) and (I < Cards) then
  begin
    X := ARect.Left + 15 * FScale;
    R := TRectF.Create(X, ARect.Top + 38 * FScale, X + CardW, ARect.Bottom - 10 * FScale);
    Box(ACanvas, R, CPanelAlt, CBorder, 10);
    Pct := Max(0, 100 * FSnapshot.PeriodCost / FSnapshot.SpendingLimit);
    Text(ACanvas, TRectF.Create(R.Left + 10 * FScale, R.Top + 5 * FScale, R.Right - 80 * FScale, R.Top + 27 * FScale), 'API-Ausgaben', 9, CText, True);
    Text(ACanvas, TRectF.Create(R.Right - 80 * FScale, R.Top + 5 * FScale, R.Right - 9 * FScale, R.Top + 27 * FScale),
      FormatLimitPercent(Pct), 15, LimitColor(Pct), True, TTextAlign.Trailing);
    Track := TRectF.Create(R.Left + 10 * FScale, R.Top + 34 * FScale, R.Right - 10 * FScale, R.Top + 42 * FScale);
    ACanvas.Fill.Color := CBorder;
    ACanvas.FillRect(Track, 4 * FScale, 4 * FScale, AllCorners, 1);
    Fill := Track;
    Fill.Right := Fill.Left + Fill.Width * Clamp(Pct, 0, 100) / 100;
    ACanvas.Fill.Color := LimitColor(Pct);
    ACanvas.FillRect(Fill, 4 * FScale, 4 * FScale, AllCorners, 1);
    Text(ACanvas, TRectF.Create(R.Left + 10 * FScale, R.Top + 45 * FScale, R.Right - 10 * FScale, R.Bottom - 3 * FScale),
      FormatMoney(FSnapshot.PeriodCost, FSnapshot.Currency) + ' von ' + FormatMoney(FSnapshot.SpendingLimit, FSnapshot.Currency), 8, CMuted);
    Inc(I);
  end;
  while (I < Cards) and (I - Ord(FSnapshot.SpendingLimit > 0) < Count) do
  begin
    X := ARect.Left + 15 * FScale + I * (CardW + Gap);
    R := TRectF.Create(X, ARect.Top + 38 * FScale, X + CardW, ARect.Bottom - 10 * FScale);
    with FSnapshot.RateLimits[I - Ord(FSnapshot.SpendingLimit > 0)] do
    begin
      IsCodex := Id.StartsWith('codex', True);
      if IsCodex then
      begin
        Box(ACanvas, R, CCodexCard, CCodexBorder, 10);
        NormalColor := CCodex;
        DetailColor := CCodexMuted;
      end
      else
      begin
        Box(ACanvas, R, CPanelAlt, CBorder, 10);
        NormalColor := CGreen;
        DetailColor := CMuted;
      end;
      Pct := Max(0, UsedPercent);
      NameText := Name;
      Text(ACanvas, TRectF.Create(R.Left + 10 * FScale, R.Top + 5 * FScale, R.Right - 80 * FScale, R.Top + 27 * FScale), NameText, 9, NormalColor, True);
      Text(ACanvas, TRectF.Create(R.Right - 80 * FScale, R.Top + 5 * FScale, R.Right - 9 * FScale, R.Top + 27 * FScale), FormatLimitPercent(Pct),
        15, LimitColor(Pct, NormalColor), True, TTextAlign.Trailing);
      Track := TRectF.Create(R.Left + 10 * FScale, R.Top + 34 * FScale, R.Right - 10 * FScale, R.Top + 42 * FScale);
      ACanvas.Fill.Color := IfThen(IsCodex, CCodexTrack, CBorder);
      ACanvas.FillRect(Track, 4 * FScale, 4 * FScale, AllCorners, 1);
      Fill := Track;
      Fill.Right := Fill.Left + Fill.Width * Clamp(Pct, 0, 100) / 100;
      ACanvas.Fill.Color := LimitColor(Pct, NormalColor);
      ACanvas.FillRect(Fill, 4 * FScale, 4 * FScale, AllCorners, 1);
      if ResetsAt > 0 then
        ResetText := WindowName + ' · Reset ' + FormatDateTime('dd.mm. hh:nn', ResetsAt)
      else
        ResetText := WindowName;
      if Available and (UsedPercent >= 100) and IsCodex then
      begin
        Text(ACanvas, TRectF.Create(R.Left + 10 * FScale, R.Top + 45 * FScale,
          R.Right - 10 * FScale, R.Top + 62 * FScale), ResetText, 8, DetailColor);
        if UsesCredits then
          CreditText := 'Credits werden verbraucht'
        else if CreditUsageBlocked then
          CreditText := 'Credit-Nutzung gesperrt'
        else if CreditsAvailable then
          CreditText := 'Keine Credits verfügbar'
        else
          CreditText := 'Credit-Guthaben nicht verfügbar';
        BalanceText := '';
        if CreditsAvailable then
        begin
          if UnlimitedCredits then
            BalanceText := 'Unbegrenzte Credits'
          else if CreditBalanceAvailable then
            BalanceText := 'Noch ' + FormatFloat('#,##0.##', CreditBalance,
              GermanFormatSettings) + ' Credits'
          else
            BalanceText := 'Restguthaben nicht gemeldet';
        end;
        Text(ACanvas, TRectF.Create(R.Left + 10 * FScale, R.Top + 62 * FScale,
          R.Right - 10 * FScale, R.Top + 80 * FScale), CreditText, 8, CWarning, True);
        Text(ACanvas, TRectF.Create(R.Left + 10 * FScale, R.Top + 80 * FScale,
          R.Right - 10 * FScale, R.Bottom - 3 * FScale), BalanceText, 8, CCodex);
      end
      else
        Text(ACanvas, TRectF.Create(R.Left + 10 * FScale, R.Top + 45 * FScale, R.Right - 10 * FScale, R.Bottom - 3 * FScale), ResetText, 8, DetailColor);
    end;
    Inc(I);
  end;
  if Cards = 1 then
    if (Count = 0) and (FSnapshot.SpendingLimit <= 0) then
      Text(ACanvas, TRectF.Create(ARect.Left + 15 * FScale, ARect.Top + 38 * FScale, ARect.Right - 15 * FScale, ARect.Bottom - 10 * FScale),
        System.StrUtils.IfThen(CodexAuthenticationMessage(FSnapshot.CodexError) <> '',
          CodexAuthenticationMessage(FSnapshot.CodexError),
          'Kein Limit geliefert. Ein Budget kann in den Einstellungen hinterlegt werden.'),
        10, CMuted, False, TTextAlign.Center);
end;

procedure TDashboardRenderer.DrawCodex(const ACanvas: TCanvas;  const ARect: TRectF);
var
  Gap, W: Single;
  TodayDetail: string;

  function TokenValue(const AValue: Int64; const AAvailable: Boolean): string;
  begin
    if AAvailable then
      Result := CompactNumber(AValue)
    else
      Result := '–';
  end;

  function UsageDetail(const AText: string; const AAvailable: Boolean): string;
  begin
    if AAvailable then
      Result := AText
    else
      if CodexAuthenticationMessage(FSnapshot.CodexError) <> '' then
        Result := 'ChatGPT-Anmeldung erforderlich'
      else
        Result := 'Abfrage nicht verfügbar';
  end;

  function MonthDetail: string;
  begin
    if FSnapshot.CodexRateLimitsAvailable then
      Result := 'Reset-Credits: ' + IntToStr(FSnapshot.CodexResetCredits)
    else
      Result := 'aktueller Kalendermonat';
  end;

begin
  if not FSnapshot.CodexTodayUsageAvailable and
    (CodexAuthenticationMessage(FSnapshot.CodexError) <> '') then
    TodayDetail := 'ChatGPT-Anmeldung erforderlich'
  else if FSnapshot.CodexTodayUsageAvailable then
    TodayDetail := 'lokaler Kalendertag'
  else
    TodayDetail := 'Heute noch nicht gemeldet';
  Box(ACanvas, ARect, CCodexPanel, CCodexBorder);
  Text(ACanvas, TRectF.Create(ARect.Left + 15 * FScale, ARect.Top + 5 * FScale,
    ARect.Right - 12 * FScale, ARect.Top + 34 * FScale),
    'Codex · ChatGPT-Nutzung', 15, CCodex, True);
  Gap := 8 * FScale;
  W := (ARect.Width - 30 * FScale - Gap * 3) / 4;
  DrawKpi(ACanvas, TRectF.Create(ARect.Left + 15 * FScale, ARect.Top + 38 * FScale,
    ARect.Left + 15 * FScale + W, ARect.Bottom - 10 * FScale),
    'Tokens gesamt', TokenValue(FSnapshot.CodexLifetimeTokens,
      FSnapshot.CodexLifetimeAvailable), UsageDetail('lokaler Codex App Server',
      FSnapshot.CodexLifetimeAvailable), False, True);
  DrawKpi(ACanvas, TRectF.Create(ARect.Left + 15 * FScale + (W + Gap),
    ARect.Top + 38 * FScale, ARect.Left + 15 * FScale + (W + Gap) + W,
    ARect.Bottom - 10 * FScale), 'Tokens heute', TokenValue(FSnapshot.CodexTodayTokens,
      FSnapshot.CodexTodayUsageAvailable), TodayDetail, False, True);
  DrawKpi(ACanvas, TRectF.Create(ARect.Left + 15 * FScale + 2 * (W + Gap),
    ARect.Top + 38 * FScale, ARect.Left + 15 * FScale + 2 * (W + Gap) + W,
    ARect.Bottom - 10 * FScale), 'Tokens · 7 Tage',
    TokenValue(FSnapshot.CodexSevenDayTokens, FSnapshot.CodexDailyUsageAvailable),
    UsageDetail('rollierend', FSnapshot.CodexDailyUsageAvailable), False, True);
  DrawKpi(ACanvas, TRectF.Create(ARect.Left + 15 * FScale + 3 * (W + Gap),
    ARect.Top + 38 * FScale, ARect.Right - 15 * FScale, ARect.Bottom - 10 * FScale),
    'Tokens · Monat', TokenValue(FSnapshot.CodexMonthTokens,
      FSnapshot.CodexDailyUsageAvailable), UsageDetail(MonthDetail,
      FSnapshot.CodexDailyUsageAvailable), False, True);
end;

procedure TDashboardRenderer.Render(const ACanvas: TCanvas; const ARect: TRectF);
var
  Margin, Gap, HeaderH, KpiH, ContentTop, ContentBottom, ColLeftW,
    Top, KpiW, FooterH, LimitsTop: Single;
  I: Integer;
  KpiRects: array[0..3] of TRectF;
  DetailRects: TDashboardDetailRects;
  LimitPct, Detail: string;
begin
  if (ACanvas = nil) or (ARect.Width <= 0) or (ARect.Height <= 0) then
    Exit;
  FScale := Clamp(Min(ARect.Width / 1920, ARect.Height / 1080), 0.62, 1.35);
  FModelReferences := FSnapshot.PriceCatalog.Models;
  ACanvas.Fill.Kind := TBrushKind.Solid;
  ACanvas.Fill.Color := CBackground;
  ACanvas.FillRect(ARect, 1);
  Margin := Clamp(ARect.Width * 0.019, 12, 36);
  Gap := 12 * FScale;
  HeaderH := 78 * FScale;
  KpiH := 112 * FScale;
  FooterH := 18 * FScale;
  DrawHeader(ACanvas, TRectF.Create(ARect.Left + Margin, ARect.Top + 15 * FScale,
    ARect.Right - Margin, ARect.Top + 15 * FScale + HeaderH));
  Top := ARect.Top + 15 * FScale + HeaderH + Gap;
  KpiW := (ARect.Width - 2 * Margin - 3 * Gap) / 4;
  for I := 0 to 3 do
    KpiRects[I] := TRectF.Create(ARect.Left + Margin + I * (KpiW + Gap), Top, ARect.Left + Margin + I * (KpiW + Gap) + KpiW, Top + KpiH);
  DrawKpi(ACanvas, KpiRects[0], 'Kosten · letzte 30 Tage', FormatMoney(FSnapshot.Cost30Days, FSnapshot.Currency), 'alle Projekte der Organisation', True);
  if FSnapshot.CostTodayAvailable then
    DrawKpi(ACanvas, KpiRects[1], 'Kosten · heute (UTC)', FormatMoney(FSnapshot.CostToday, FSnapshot.Currency), 'Kosten können zeitverzögert eintreffen')
  else
    DrawKpi(ACanvas, KpiRects[1], 'Kosten · heute (UTC)', '–', 'Heute noch keine Kosten gemeldet');
  DrawKpi(ACanvas, KpiRects[2], 'Anfragen · letzte 7 Tage', CompactNumber(FSnapshot.Requests7Days), CompactNumber(FSnapshot.RequestsToday) + ' heute');
  DrawKpi(ACanvas, KpiRects[3], 'Tokens · letzte 7 Tage', CompactNumber(FSnapshot.Tokens7Days), CompactNumber(FSnapshot.TokensToday) + ' heute');

  ContentTop := Top + KpiH + Gap;
  ContentBottom := ARect.Bottom - Margin - FooterH;
  ColLeftW := (ARect.Width - 2 * Margin - Gap) * 0.61;
  LimitsTop := ContentTop + (ContentBottom - ContentTop) * 0.61;
  for I := 0 to Min(Length(FSnapshot.RateLimits), 4 - Ord(FSnapshot.SpendingLimit > 0)) - 1 do
    if FSnapshot.RateLimits[I].Available and
      (FSnapshot.RateLimits[I].UsedPercent >= 100) and
      FSnapshot.RateLimits[I].Id.StartsWith('codex', True) then
    begin
      LimitsTop := LimitsTop - 38 * FScale;
      Break;
    end;
  DrawChart(ACanvas, TRectF.Create(ARect.Left + Margin, ContentTop, ARect.Left + Margin + ColLeftW, LimitsTop));
  DrawLimits(ACanvas, TRectF.Create(ARect.Left + Margin, LimitsTop + Gap,
    ARect.Left + Margin + ColLeftW, ContentTop + (ContentBottom - ContentTop) * 0.78));
  DrawCodex(ACanvas, TRectF.Create(ARect.Left + Margin, ContentTop + (ContentBottom - ContentTop) * 0.78 + Gap,
    ARect.Left + Margin + ColLeftW, ContentBottom));
  DetailRects := DashboardDetailRects(ARect);
  DrawModels(ACanvas, DetailRects.Models);
  DrawServices(ACanvas, DetailRects.Services);
  DrawModelReference(ACanvas, DetailRects.Prices);
  if FSnapshot.SpendingLimit > 0 then
    LimitPct := FormatFloat('0', 100 * FSnapshot.PeriodCost / FSnapshot.SpendingLimit) + '%'
  else
    LimitPct := 'kein Budget';
  Detail := FSnapshot.SourceText + ' · Periode ' + FormatDateTime('dd.mm.', FSnapshot.PeriodStart) + '–' + FormatDateTime('dd.mm.yyyy', FSnapshot.PeriodEnd - 1) + ' · ' + LimitPct;
  Text(ACanvas, TRectF.Create(ARect.Left + Margin, ContentBottom + 2 * FScale, ARect.Right - Margin, ARect.Bottom), Detail, 8, CMuted, False, TTextAlign.Leading);
end;

procedure TDashboardRenderer.RenderCompanion(const ACanvas: TCanvas; const ARect: TRectF; const ARevealed: Boolean; const ASecondsRemaining: Integer);
var
  Center: TRectF;
begin
  ACanvas.Fill.Color := TAlphaColorRec.Black;
  ACanvas.FillRect(ARect, 1);
  if not ARevealed then
    Exit;
  FScale := Clamp(Min(ARect.Width / 1000, ARect.Height / 700), 0.7, 1.4);
  Center := TRectF.Create(ARect.Left + ARect.Width * 0.16, ARect.Top + ARect.Height * 0.2, ARect.Right - ARect.Width * 0.16, ARect.Bottom - ARect.Height * 0.2);
  Box(ACanvas, Center, CPanel, CBorder, 18);
  Text(ACanvas, TRectF.Create(Center.Left + 24 * FScale, Center.Top + 20 * FScale, Center.Right - 24 * FScale, Center.Top + 72 * FScale),
    'Dashboard läuft auf dem externen Monitor', 22, CText, True, TTextAlign.Center);
  Text(ACanvas, TRectF.Create(Center.Left + 24 * FScale, Center.Top + 84 * FScale, Center.Right - 24 * FScale, Center.Top + 132 * FScale),
    FSnapshot.StatusText + ' · ' + FormatDateTime('dd.mm.yyyy hh:nn:ss', FSnapshot.LastUpdated), 13, CMuted, False, TTextAlign.Center);
  Text(ACanvas, TRectF.Create(Center.Left + 24 * FScale, Center.Top + 140 * FScale, Center.Right - 24 * FScale, Center.Top + 200 * FScale),
    'Dieser integrierte Statusbildschirm wird nach ' + IntToStr(Max(0, ASecondsRemaining div 60)) + ' Minuten wieder schwarz.', 12, CMuted, False, TTextAlign.Center);
  Text(ACanvas, TRectF.Create(Center.Left + 24 * FScale, Center.Bottom - 85 * FScale, Center.Right - 24 * FScale, Center.Bottom - 25 * FScale),
    'Erneut tippen, um die Einstellungen zu öffnen.', 11, CBlue, False, TTextAlign.Center);
end;

end.
