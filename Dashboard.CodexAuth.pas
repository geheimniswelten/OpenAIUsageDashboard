unit Dashboard.CodexAuth;

interface

function CodexAuthenticationMessage(const AError: string): string;

implementation

uses
  System.SysUtils, System.RegularExpressions;

function CodexAuthenticationMessage(const AError: string): string;
var
  Text: string;
begin
  Result := '';
  Text := LowerCase(AError);
  if Pos('chatgpt-anmeldung abgelaufen', Text) > 0 then
    Exit('ChatGPT-Anmeldung abgelaufen. Bitte in den Einstellungen erneut anmelden.');
  if Pos('chatgpt-anmeldung fehlt', Text) > 0 then
    Exit('ChatGPT-Anmeldung fehlt. Bitte in den Einstellungen mit ChatGPT anmelden.');
  if Pos('chatgpt-anmeldung ungültig', Text) > 0 then
    Exit('ChatGPT-Anmeldung ungültig. Bitte in den Einstellungen erneut anmelden.');

  if TRegEx.IsMatch(Text,
    'token[_ -](expired|revoked)|authentication token has expired|' +
    'refresh[_ -]token[^\r\n]{0,80}(reused|expired|invalid|revoked)|' +
    '(reused|expired|invalid|revoked)[^\r\n]{0,40}refresh[_ -]token|' +
    'invalid authentication|authentication (has )?expired') then
    Exit('ChatGPT-Anmeldung abgelaufen. Bitte in den Einstellungen erneut anmelden.');

  if TRegEx.IsMatch(Text,
    '(chatgpt )?(authentication|login|sign[_ -]?in) (is )?required|' +
    'not (logged|signed) in|no (chatgpt )?(authentication|credentials)|' +
    'missing (chatgpt )?(authentication|credentials)') then
    Exit('ChatGPT-Anmeldung fehlt. Bitte in den Einstellungen mit ChatGPT anmelden.');

  if TRegEx.IsMatch(Text,
    '(^|[^0-9])401\s+unauthorized\b|\bhttp(/\d(\.\d)?)?\s+401\b|' +
    '"status"\s*:\s*401\b|\bstatus( code)?[ :=]+401\b') then
    Result := 'ChatGPT-Anmeldung ungültig. Bitte in den Einstellungen erneut anmelden.';
end;

end.
