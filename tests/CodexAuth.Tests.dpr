program CodexAuthTests;

{$APPTYPE CONSOLE}

uses
  System.SysUtils,
  Dashboard.CodexAuth in '..\Dashboard.CodexAuth.pas';

const
  Expired = 'ChatGPT-Anmeldung abgelaufen. Bitte in den Einstellungen erneut anmelden.';
  Missing = 'ChatGPT-Anmeldung fehlt. Bitte in den Einstellungen mit ChatGPT anmelden.';
  Invalid = 'ChatGPT-Anmeldung ungültig. Bitte in den Einstellungen erneut anmelden.';

type
  TCase = record
    Input: string;
    Expected: string;
  end;

const
  Cases: array[0..20] of TCase = (
    (Input: ''; Expected: ''),
    (Input: Expired; Expected: Expired),
    (Input: Missing; Expected: Missing),
    (Input: Invalid; Expected: Invalid),
    (Input: 'Codex-Limits: Codex App Server: failed to fetch codex rate limits: GET https://chatgpt.com/backend-api/wham/usage failed: 401 Unauthorized; content-type=text/plain; body={"error":{"message":"Your authentication token has expired. Please try refreshing it.","type":"invalid_request_error","code":"token_expired"},"status":401}'; Expected: Expired),
    (Input: 'Codex limits: token_expired; usage: 429 too many requests'; Expected: Expired),
    (Input: 'TOKEN_REVOKED'; Expected: Expired),
    (Input: 'refresh token reused'; Expected: Expired),
    (Input: 'refresh_token expired'; Expected: Expired),
    (Input: 'invalid refresh token'; Expected: Expired),
    (Input: 'Invalid authentication'; Expected: Expired),
    (Input: 'Your authentication token has expired'; Expected: Expired),
    (Input: 'ChatGPT authentication required'; Expected: Missing),
    (Input: 'not logged in'; Expected: Missing),
    (Input: 'sign-in required'; Expected: Missing),
    (Input: 'GET /usage failed: 401 Unauthorized'; Expected: Invalid),
    (Input: 'HTTP 401'; Expected: Invalid),
    (Input: '{"status": 401}'; Expected: Invalid),
    (Input: '429 Too Many Requests: model capacity'; Expected: ''),
    (Input: 'network timeout'; Expected: ''),
    (Input: 'arbitrarysubstringunauthorized and model 4012'; Expected: '')
  );
var
  I: Integer;
  Actual: string;
begin
  for I := Low(Cases) to High(Cases) do
  begin
    Actual := CodexAuthenticationMessage(Cases[I].Input);
    if Actual <> Cases[I].Expected then
    begin
      Writeln('FAIL case ', I, ': ', Actual);
      Halt(1);
    end;
  end;
  Writeln('OK: ', Length(Cases), ' cases');
end.
