unit zplview_ipc;

{ Einzelinstanz fuer "Oeffnen mit": Wird zplview.exe mit einer Datei gestartet,
  waehrend schon eine Instanz laeuft, reicht die neue Instanz den Dateinamen per
  WM_COPYDATA an die laufende weiter und beendet sich.

  Die laufende Instanz lauscht dazu mit einem unsichtbaren Nachrichtenfenster
  (HWND_MESSAGE) mit fester Fensterklasse. Das ist unabhaengig vom Hauptfenster,
  dessen Handle sich z. B. beim Umschalten von "immer im Vordergrund" aendert.

  Die Windows-Unit bleibt bewusst hier gekapselt, damit sie im Hauptformular
  keine Namen wie DeleteFile ueberdeckt. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils;

type
  TIpcFileEvent = procedure(const FileName: string) of object;
  TIpcActivateEvent = procedure of object;

// True, wenn eine laufende Instanz die Datei uebernommen bzw. ('' = keine
// Datei) sich nach vorn geholt hat
function  SendToRunningInstance(const FileName: string): Boolean;
procedure StartIpcListener(AHandler: TIpcFileEvent; AActivate: TIpcActivateEvent);
procedure StopIpcListener;
// Fenster nach vorn holen (die sendende Instanz hat es dafuer freigegeben)
procedure ForceForeground(AHandle: THandle);

implementation

{$IFDEF WINDOWS}
uses
  Windows, Forms;

const
  IPC_CLASS : WideString = 'ZPLViewer.IPC.1';
  IPC_MUTEX : WideString = 'Local\ZPLViewer.Instance';
  IPC_MAGIC = $5A504C31;          // 'ZPL1' - nur eigene Nachrichten annehmen
  HWND_MSG  = HWND(-3);           // HWND_MESSAGE
  SEND_TIMEOUT    = 10000;        // ms, die laufende Instanz kann gerade rendern
  STARTUP_WAIT    = 5000;         // ms, falls die andere Instanz gerade startet

function AllowSetForegroundWindow(dwProcessId: DWORD): BOOL; stdcall;
  external 'user32' name 'AllowSetForegroundWindow';

type
  TIpcReceiver = class
    procedure Deliver(Data: PtrInt);
  end;

var
  FWnd        : HWND = 0;
  FMutex      : THandle = 0;
  FOtherExists: Boolean = False;  // beim Start lief (oder startete) schon eine Instanz
  FHandler    : TIpcFileEvent = nil;
  FActivate   : TIpcActivateEvent = nil;
  FPending    : TStringList = nil;
  FReceiver   : TIpcReceiver = nil;

// Asynchron ausgefuehrt, damit der Absender nicht auf das Rendern warten muss
procedure TIpcReceiver.Deliver(Data: PtrInt);
var fn: string;
begin
  if (FPending=nil) or (FPending.Count=0) then exit;
  fn:=FPending[0];
  FPending.Delete(0);
  if Assigned(FHandler) then FHandler(fn);
end;

function IpcWndProc(h: HWND; msg: UINT; wp: WPARAM; lp: LPARAM): LRESULT; stdcall;
var
  cds: PCopyDataStruct;
  s  : string;
begin
  if msg=WM_COPYDATA then begin
    cds:=PCopyDataStruct(lp);
    if (cds<>nil) and (cds^.dwData=IPC_MAGIC) and (cds^.cbData<=32768) then begin
      SetLength(s, cds^.cbData);
      if cds^.cbData>0 then Move(cds^.lpData^, s[1], cds^.cbData);
      // Vordergrund sofort, solange der Absender noch wartet und die
      // Freigabe (AllowSetForegroundWindow) gilt
      if Assigned(FActivate) then FActivate();
      FPending.Add(s);
      Application.QueueAsyncCall(@FReceiver.Deliver, 0);
      Result:=1;
      exit;
    end;
  end;
  Result:=DefWindowProcW(h, msg, wp, lp);
end;

function FindListener: HWND;
begin
  Result:=FindWindowExW(HWND_MSG, 0, PWideChar(IPC_CLASS), nil);
end;

function SendToRunningInstance(const FileName: string): Boolean;
var
  h    : HWND;
  pid  : DWORD;
  cds  : TCopyDataStruct;
  res  : DWORD_PTR;
  waited: Integer;
begin
  Result:=False;
  h:=FindListener;
  // Startet die andere Instanz gerade erst (z. B. zwei Downloads kurz
  // nacheinander), ist ihr Nachrichtenfenster noch nicht da - kurz warten.
  waited:=0;
  while (h=0) and FOtherExists and (waited<STARTUP_WAIT) do begin
    Sleep(100);
    Inc(waited, 100);
    h:=FindListener;
  end;
  if h=0 then exit;

  pid:=0;
  GetWindowThreadProcessId(h, @pid);
  if pid<>0 then AllowSetForegroundWindow(pid);

  cds.dwData:=IPC_MAGIC;
  cds.cbData:=Length(FileName);
  cds.lpData:=PChar(FileName);
  res:=0;
  if SendMessageTimeoutW(h, WM_COPYDATA, 0, LPARAM(@cds),
       SMTO_ABORTIFHUNG, SEND_TIMEOUT, @res)<>0 then
    Result:=(res=1);
end;

procedure StartIpcListener(AHandler: TIpcFileEvent; AActivate: TIpcActivateEvent);
var wc: TWndClassExW;
begin
  if FWnd<>0 then exit;
  FHandler:=AHandler;
  FActivate:=AActivate;
  if FPending=nil then FPending:=TStringList.Create;
  if FReceiver=nil then FReceiver:=TIpcReceiver.Create;
  FillChar(wc, SizeOf(wc), 0);
  wc.cbSize:=SizeOf(wc);
  wc.lpfnWndProc:=WNDPROC(@IpcWndProc);
  wc.hInstance:=HInstance;
  wc.lpszClassName:=PWideChar(IPC_CLASS);
  if RegisterClassExW(wc)=0 then exit;
  FWnd:=CreateWindowExW(0, PWideChar(IPC_CLASS), nil, 0, 0, 0, 0, 0,
                        HWND_MSG, 0, HInstance, nil);
end;

procedure StopIpcListener;
begin
  FHandler:=nil;
  FActivate:=nil;
  if FWnd<>0 then begin
    DestroyWindow(FWnd);
    FWnd:=0;
    Windows.UnregisterClassW(PWideChar(IPC_CLASS), HInstance);
  end;
  if FReceiver<>nil then begin
    Application.RemoveAsyncCalls(FReceiver);
    FreeAndNil(FReceiver);
  end;
  FreeAndNil(FPending);
end;

procedure ForceForeground(AHandle: THandle);
begin
  if AHandle=0 then exit;
  if IsIconic(AHandle) then ShowWindow(AHandle, SW_RESTORE);
  SetForegroundWindow(AHandle);
end;

initialization
  // Bleibt bis Prozessende offen und zeigt anderen Instanzen, dass diese laeuft
  FMutex:=CreateMutexW(nil, False, PWideChar(IPC_MUTEX));
  FOtherExists:=(GetLastError=ERROR_ALREADY_EXISTS);

finalization
  if FMutex<>0 then CloseHandle(FMutex);

{$ELSE}

function SendToRunningInstance(const FileName: string): Boolean;
begin
  Result:=False;
end;

procedure StartIpcListener(AHandler: TIpcFileEvent; AActivate: TIpcActivateEvent);
begin
end;

procedure StopIpcListener;
begin
end;

procedure ForceForeground(AHandle: THandle);
begin
end;

{$ENDIF}

end.
