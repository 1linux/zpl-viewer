unit zplview_main;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs, Menus, ExtCtrls,
  StdCtrls, ComCtrls, Sockets, ssockets, fphttpclient, openssl, opensslsockets,
  zplview_settings, dateutils,
  INIFiles, Printers, lazlogger, DefaultTranslator, LCLType, LCLIntf, Math;

const
  MAX_ZPL_SIZE         = 4*1024*1024; // Obergrenze fuer einen ZPL-Job (Bytes)
  SOCKET_IO_TIMEOUT    = 5000;        // ms ohne Daten, danach gilt der Job als komplett
  HTTP_CONNECT_TIMEOUT = 10000;       // ms
  HTTP_IO_TIMEOUT      = 30000;       // ms
  ACCEPT_IDLE_TIMEOUT  = 20;          // ms, die ein Timer-Tick im accept() wartet
  RULER_GRIP           = 15;          // Groesse des Lineal-Anfassers (Pixel)
  RAW_FILENAME         = 'rawdata.txt';
  RATE_LIMIT_RETRIES   = 3;           // Wiederholungen bei HTTP 429 (Labelary-Ratenlimit)
  RATE_LIMIT_MAX_WAIT  = 5;           // s, laengste Wartezeit pro Wiederholung
  CODE_PANEL_COLLAPSED = 15;          // Breite des eingeklappten Code-Panels (nur Streifen)
  CODE_PANEL_MIN_OPEN  = 50;          // ab dieser Breite gilt das Panel als offen
  CODE_PANEL_WIDTH     = 450;         // Breite des aufgeklappten Code-Panels
  IMAGE_MIN_WIDTH      = 200;         // Mindestbreite fuer das Etikettenbild

resourcestring
  rsSslMissing        = 'OpenSSL konnte nicht geladen werden.'+LineEnding+
                        'libssl-1_1.dll und libcrypto-1_1.dll müssen im Programmverzeichnis liegen.';
  rsLabelaryHttpError = 'Labelary Error (HTTP %d):'+LineEnding+'%s';
  rsNoMessage         = '(keine Meldung) %s';
  rsRetryAfter        = 'Wiederholung frühestens in %s Sekunden möglich.';
  rsIncompletePng     = 'Labelary meldet HTTP 200, lieferte aber kein vollständiges PNG.'+
                        LineEnding+'Empfangen: %d Bytes.';
  rsResponseStart     = 'Anfang der Antwort:';
  rsRawDataFile       = 'Rohdaten: %s';
  rsPngDecodeFailed   = 'PNG konnte nicht dekodiert werden (%s: %s).'+LineEnding+'Empfangen: %d Bytes.';
  rsConnectFailed     = 'Verbindung zu Labelary fehlgeschlagen:'+LineEnding+'%s: %s'+
                        LineEnding+LineEnding+'URL: %s';
  rsPrinterInvalid    = 'Eingestellter Drucker ungültig';
  rsNothingToPrint    = 'Es gibt nichts zu drucken!';
  rsPrintFailed       = 'Drucken fehlgeschlagen:'+LineEnding+'%s';
  rsSavePngFailed     = 'PNG konnte nicht gespeichert werden:'+LineEnding+'%s'+LineEnding+'%s';
  rsSaveRawFailed     = 'Rohdaten konnten nicht gespeichert werden:'+LineEnding+'%s'+LineEnding+'%s';
  rsServerStartFailed = 'Der Empfang auf %s:%d konnte nicht gestartet werden:'+LineEnding+'%s'+
                        LineEnding+LineEnding+'Ist der Port bereits belegt (z. B. durch eine zweite Instanz)?';
  rsServerOff         = 'Port %d: aus';
  rsJobTooLarge       = 'Empfangener Job ist größer als %d MB und wurde verworfen.';
  rsTextTooLarge      = 'Der ZPL-Code ist größer als %d MB.';
  rsLabelPos          = 'Etikett %d/%d';
  rsLabelLoading      = 'Lade Etikett %d/%d ...';
  rsLabelFailed       = 'Etikett %d/%d konnte nicht geladen werden.'+LineEnding+LineEnding+'%s';
  rsOutputAborted     = 'Speichern/Drucken wurde abgebrochen.';
  rsSaveSettingsFailed= 'Einstellungen konnten nicht gespeichert werden:'+LineEnding+'%s'+LineEnding+'%s';

type
  TRulerKind = (rkNone, rkVertical, rkHorizontal);

  TRuler = record
    Kind: TRulerKind;
    Pos : Integer;   // in Bildpunkten des Etiketts, unabhaengig von der Zoomstufe
  end;

  { TForm1 }

  TForm1 = class(TForm)
    BLabelNext: TButton;
    BLabelPrev: TButton;
    BRenderManual: TButton;
    Image1: TImage;
    LLabelPos: TLabel;
    MainMenu1: TMainMenu;
    MSourceCode: TMemo;
    MenuItem1: TMenuItem;
    MenuItem2: TMenuItem;
    MenuItem3: TMenuItem;
    AcceptTimer: TTimer;
    Panel1: TPanel;
    Panel2: TPanel;
    PanelNav: TPanel;
    Shape1: TShape;
    StatusBar1: TStatusBar;
    TBLock: TToggleBox;
    procedure AcceptTimerTimer(Sender: TObject);
    procedure BLabelNextClick(Sender: TObject);
    procedure BLabelPrevClick(Sender: TObject);
    procedure BRenderManualClick(Sender: TObject);
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure FormResize(Sender: TObject);
    procedure Image1DragDrop(Sender, Source: TObject; X, Y: Integer);
    procedure Image1DragOver(Sender, Source: TObject; X, Y: Integer;
      State: TDragState; var Accept: Boolean);
    procedure Image1Paint(Sender: TObject);
    procedure MenuItem2Click(Sender: TObject);
    procedure MenuItem3Click(Sender: TObject);
    procedure MSourceCodeChange(Sender: TObject);
    procedure Panel2Click(Sender: TObject);
    procedure Shape1EndDrag(Sender, Target: TObject; X, Y: Integer);
    procedure Shape1MouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure Shape1MouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure Shape1StartDrag(Sender: TObject; var DragObject: TDragObject);
    procedure StatusBar1Click(Sender: TObject);
  private
    socket : TINetServer;
    zpldata : string;          // zuletzt empfangener/gerenderter ZPL-Code
    rulerDragKind: TRulerKind;
    rulerDragPos : Integer;         // Position waehrend des Ziehens (Image1-Koordinaten)
    rulers  : array of TRuler;
    RulersVisible : Boolean;
    settings : ZViewSettings;
    jobCnt: Integer;
    inifile  : string;
    FBusy : Boolean;           // verhindert verschachteltes Rendern
    FLabels: array of TMemoryStream; // PNG je Etikett des Jobs, nil = noch nicht geladen
    FLabelIndex: Integer;      // angezeigtes Etikett (0-basiert)
    FCodeGrow : Integer;       // um so viel ist das Fenster beim Aufklappen gewachsen
    FCodeShift: Integer;       // um so viel ist das Fenster dabei nach links gerueckt
    FCodeOpen : Boolean;       // Code-Panel aufgeklappt
    function  StartServer(const ABindAdr: string; APort: Integer): Boolean;
    procedure StopServer;
    procedure ReadJetData(Sender: TObject; DataStream: TSocketStream);
    procedure GetLabelaryData(AOutput: Boolean; AKeepIndex: Boolean = False);
    function  FetchLabelaryPng(Index: Integer; PngData: TMemoryStream;
                               out LabelCount: Integer; out ErrorMsg: string): Boolean;
    function  LoadLabel(Index: Integer; out ErrorMsg: string): Boolean;
    function  DisplayLabel(Index: Integer): Boolean;
    procedure GotoLabel(Index: Integer);
    procedure ClearLabels;
    procedure UpdateLabelNav;
    procedure AdjustCodePanel;
    function  NeedsAllLabels: Boolean;
    procedure NothingHappened(Sender: TObject);
    procedure LoadSettings;
    procedure SaveSettings;
    procedure ResetSettings;
    procedure SanitizeSettings;
    procedure UpdateStatusInfo;
    function  IniFileName():string;
    function  GetLANIp():string;
    function  OutputDir: string;
    procedure RePrint;
    procedure SavePngs;
    procedure SaveRaw(const data:string);
    function  ImageRect(out R: TRect): Boolean;
    function  ScreenToPicture(Kind: TRulerKind; ScreenPos: Integer; const R: TRect): Integer;
    function  PictureToScreen(Kind: TRulerKind; PicPos: Integer; const R: TRect): Integer;
  public

  end;

var
  Form1: TForm1;

implementation

{$R *.lfm}

{ TForm1 }

// Ermittelt die lokale IP, ueber die das Internet erreicht wuerde.
// Ein UDP-connect sendet keine Pakete und blockiert nicht - funktioniert
// also auch offline bzw. hinter einer Firewall ohne Verzoegerung.
function TForm1.GetLANIp():string;
var
  s  : LongInt;
  addr: TInetSockAddr;
  len: TSockLen;
begin
  Result:='127.0.0.1';
  s:=fpSocket(AF_INET, SOCK_DGRAM, 0);
  if s<0 then exit;
  try
    FillChar(addr, SizeOf(addr), 0);
    addr.sin_family:=AF_INET;
    addr.sin_port:=htons(80);
    addr.sin_addr:=StrToNetAddr('1.1.1.1');
    if fpConnect(s, psockaddr(@addr), SizeOf(addr))<>0 then exit;
    len:=SizeOf(addr);
    if fpGetSockName(s, psockaddr(@addr), @len)<>0 then exit;
    Result:=NetAddrToStr(addr.sin_addr);
  finally
    CloseSocket(s);
  end;
end;

// Portabler Modus (Idee: Fork khcloud-net/zpl-viewer): liegt eine INI mit
// dem Namen der EXE neben dieser, wird sie benutzt - z. B. fuer den Betrieb
// vom USB-Stick oder Netzlaufwerk. Sonst wie bisher im Benutzerprofil.
function  TForm1.IniFileName():string;
var i, portable:string;
begin
  i:=ChangeFileExt(ExtractFileName(Application.ExeName),'.ini');
  portable:=ExtractFilePath(Application.ExeName)+i;
  if FileExists(portable) then
    exit(portable);
  if GetEnvironmentVariable('APPDATA')<>'' then
    IniFileName:=GetEnvironmentVariable('APPDATA')+'\'+i
  else if GetEnvironmentVariable('HOME')<>'' then
    IniFileName:=GetEnvironmentVariable('HOME')+'/.config/'+i
  else
    IniFileName:=i;
end;

// Startet den TCP-Empfang. Bei einem Fehler (z. B. Port belegt) bleibt die
// Anwendung bedienbar, der Empfang ist dann nur abgeschaltet.
function TForm1.StartServer(const ABindAdr: string; APort: Integer): Boolean;
begin
  StopServer;
  Result:=False;
  try
    socket:=TINetServer.Create(ABindAdr, APort);
    {$IFDEF UNIX}
    // Unter Windows erlaubt SO_REUSEADDR das Binden an einen bereits belegten
    // Port - dann wuerden Portkonflikte nicht erkannt. Nur unter Unix setzen.
    socket.ReuseAddress:=True;
    {$ENDIF}
    socket.MaxConnections:=1;
    socket.AcceptIdleTimeOut:=ACCEPT_IDLE_TIMEOUT;
    socket.OnConnect:=@ReadJetData;
    socket.OnIdle:=@NothingHappened;
    socket.Bind;
    socket.Listen;
    Result:=True;
  except
    on E: Exception do begin
      FreeAndNil(socket);
      ShowMessage(Format(rsServerStartFailed,[ABindAdr,APort,E.Message]));
    end;
  end;
  AcceptTimer.Enabled:=Result;
end;

procedure TForm1.StopServer;
begin
  AcceptTimer.Enabled:=False;
  FreeAndNil(socket);
end;

procedure TForm1.UpdateStatusInfo;
var ip: string;
begin
  StatusBar1.Panels[1].Text:=IntToStr(settings.rotation);
  if socket=nil then
    StatusBar1.Panels[3].Text:=Format(rsServerOff,[settings.tcpport])
  else begin
    if (settings.bindadr='') or (settings.bindadr='0.0.0.0') then
      ip:=GetLANIp()
    else
      ip:=settings.bindadr;
    StatusBar1.Panels[3].Text:=ip+':'+IntToStr(settings.tcpport);
  end;
end;

procedure TForm1.FormCreate(Sender: TObject);
begin
  zpldata:='';
  jobCnt:=0;
  FBusy:=False;

  SetLength(rulers,0);
  rulerDragKind:=rkNone;
  RulersVisible:= True;
  Panel1.Width:=CODE_PANEL_COLLAPSED;
  FCodeGrow:=0;
  FCodeShift:=0;
  FCodeOpen:=False;
  SetLength(FLabels,0);
  FLabelIndex:=0;
  UpdateLabelNav;

  inifile:=IniFileName();
  ResetSettings;
  LoadSettings;

  StartServer(settings.bindadr, settings.tcpport);
  UpdateStatusInfo;
end;

procedure TForm1.FormDestroy(Sender: TObject);
begin
  StopServer;
  ClearLabels;
end;

// Blaettern per Tastatur - aber nicht, solange im ZPL-Editor getippt wird.
// Ist das Code-Panel eingeklappt, behaelt der Editor oft trotzdem den Fokus;
// dann gehoeren die Tasten der Navigation.
procedure TForm1.FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if (Shift<>[]) or (Length(FLabels)<2) then exit;
  if (ActiveControl is TCustomEdit) and FCodeOpen then exit;
  case Key of
    VK_LEFT, VK_PRIOR: GotoLabel(FLabelIndex-1);
    VK_RIGHT, VK_NEXT: GotoLabel(FLabelIndex+1);
    VK_HOME:           GotoLabel(0);
    VK_END:            GotoLabel(High(FLabels));
  else
    exit;
  end;
  Key:=0;
end;

procedure TForm1.BLabelPrevClick(Sender: TObject);
begin
  GotoLabel(FLabelIndex-1);
end;

procedure TForm1.BLabelNextClick(Sender: TObject);
begin
  GotoLabel(FLabelIndex+1);
end;

{ ---- Lineale ---------------------------------------------------------- }

// Tatsaechliche Zeichenflaeche des Bildes (Stretch + Proportional)
function TForm1.ImageRect(out R: TRect): Boolean;
begin
  R:=Rect(0,0,0,0);
  Result:=(Image1.Picture.Graphic<>nil) and
          (Image1.Picture.Width>0) and (Image1.Picture.Height>0);
  if Result then begin
    R:=Image1.DestRect;
    Result:=(R.Right>R.Left) and (R.Bottom>R.Top);
  end;
end;

function TForm1.ScreenToPicture(Kind: TRulerKind; ScreenPos: Integer; const R: TRect): Integer;
begin
  if Kind=rkVertical then
    Result:=(ScreenPos-R.Left)*Image1.Picture.Width div (R.Right-R.Left)
  else
    Result:=(ScreenPos-R.Top)*Image1.Picture.Height div (R.Bottom-R.Top);
end;

function TForm1.PictureToScreen(Kind: TRulerKind; PicPos: Integer; const R: TRect): Integer;
begin
  if Kind=rkVertical then
    Result:=R.Left+PicPos*(R.Right-R.Left) div Image1.Picture.Width
  else
    Result:=R.Top+PicPos*(R.Bottom-R.Top) div Image1.Picture.Height;
end;

procedure TForm1.Image1DragDrop(Sender, Source: TObject; X, Y: Integer);
var
  R: TRect;
begin
  if (Source=Shape1) and (rulerDragKind<>rkNone) and ImageRect(R) then
  begin
    // Drop it like its hot...
    SetLength(rulers,Length(rulers)+1);
    rulers[High(rulers)].Kind:=rulerDragKind;
    rulers[High(rulers)].Pos:=ScreenToPicture(rulerDragKind,rulerDragPos,R);
    rulerDragKind:=rkNone;
    StatusBar1.Panels[2].Text:='';
    Image1.Invalidate;
  end;
end;

procedure TForm1.Image1DragOver(Sender, Source: TObject; X, Y: Integer;
  State: TDragState; var Accept: Boolean);
var
  ptForm : TPoint;
  R: TRect;
begin
  if Source<>Shape1 then exit;
  Accept := True;
  RulersVisible:=True;
  if rulerDragKind=rkNone then
  begin
    // Richtung anhand der Formularposition: sobald der Mauszeiger den
    // Anfasser in eine Richtung verlaesst, ist die Lineal-Art festgelegt.
    ptForm := ScreenToClient(Mouse.CursorPos);
    if ptForm.x>=RULER_GRIP then rulerDragKind:=rkVertical;   // nach rechts gezogen
    if ptForm.y>=RULER_GRIP then rulerDragKind:=rkHorizontal; // nach unten gezogen
  end;
  // X/Y sind bereits Image1-Koordinaten
  case rulerDragKind of
    rkVertical  : rulerDragPos:=X;
    rkHorizontal: rulerDragPos:=Y;
  end;
  if (rulerDragKind<>rkNone) and ImageRect(R) then
  begin
    if rulerDragKind=rkVertical then
      StatusBar1.Panels[2].Text:='X = '+IntToStr(ScreenToPicture(rulerDragKind,rulerDragPos,R))
    else
      StatusBar1.Panels[2].Text:='Y = '+IntToStr(ScreenToPicture(rulerDragKind,rulerDragPos,R));
  end;
  Image1.Invalidate;
end;

procedure TForm1.Image1Paint(Sender: TObject);
var
  n, p : Integer;
  R: TRect;
  C: TCanvas;
begin
  if not (RulersVisible and ImageRect(R)) then exit;
  C:=Image1.Canvas;
  C.Pen.Color:=clGreen;
  for n:=0 to High(rulers) do
  begin
    p:=PictureToScreen(rulers[n].Kind,rulers[n].Pos,R);
    if rulers[n].Kind=rkVertical then
    begin
      C.MoveTo(p,0);
      C.LineTo(p,Image1.Height);
    end
    else if rulers[n].Kind=rkHorizontal then
    begin
      C.MoveTo(0,p);
      C.LineTo(Image1.Width,p);
    end;
  end;
  if rulerDragKind<>rkNone then
  begin
    C.Pen.Color:=clRed;
    if rulerDragKind=rkVertical then
    begin
      C.MoveTo(rulerDragPos,0);
      C.LineTo(rulerDragPos,Image1.Height);
    end
    else
    begin
      C.MoveTo(0,rulerDragPos);
      C.LineTo(Image1.Width,rulerDragPos);
    end;
  end;
end;

procedure TForm1.Shape1EndDrag(Sender, Target: TObject; X, Y: Integer);
begin
  rulerDragKind:=rkNone;
  StatusBar1.Panels[2].Text:='';
  Image1.Invalidate;
end;

procedure TForm1.Shape1MouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if (Button = mbLeft) and (Image1.Picture.Graphic<>nil) then
  begin
    Shape1.BeginDrag(False);
    if not RulersVisible then
    begin
      RulersVisible:=true;
      Image1.Invalidate;
    end;
  end;
  if Button = mbRight then
  begin
    SetLength(rulers,0);
    Image1.Invalidate;
  end;
end;

procedure TForm1.Shape1MouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if (Button = mbLeft) and (X<Shape1.Width) and (Y<Shape1.Height) then
  begin
    RulersVisible:=False;
    Image1.Invalidate;
  end;
end;

procedure TForm1.Shape1StartDrag(Sender: TObject; var DragObject: TDragObject);
begin
  rulerDragKind:=rkNone;
  RulersVisible:=True;
end;

{ ---- Bedienung ---------------------------------------------------------- }

procedure TForm1.MenuItem2Click(Sender: TObject);
var
  old: ZViewSettings;
  netChanged: Boolean;
begin
  FormSettings.PutSettings(settings);
  if FormSettings.ShowModal<>mrOK then exit;

  old:=settings;
  FormSettings.GetSettings(settings);
  netChanged:=(settings.tcpport<>old.tcpport) or (settings.bindadr<>old.bindadr);

  if netChanged or (socket=nil) then
    if not StartServer(settings.bindadr, settings.tcpport) then
    begin
      // Neue Adresse nicht nutzbar: bisherige Konfiguration behalten, damit
      // keine unbrauchbaren Werte gespeichert werden.
      settings.tcpport:=old.tcpport;
      settings.bindadr:=old.bindadr;
      if netChanged then
        StartServer(settings.bindadr, settings.tcpport);
    end;

  SaveSettings;
  UpdateStatusInfo;
  // Nur neu anzeigen - Speichern/Drucken passiert beim Empfang eines Jobs
  if zpldata<>'' then GetLabelaryData(False, True);
end;

procedure TForm1.MenuItem3Click(Sender: TObject);
begin
  Close;
end;

procedure TForm1.MSourceCodeChange(Sender: TObject);
begin
  TBLock.Checked:=(MSourceCode.Lines.Count > 3);
end;

// Code-Panel ein-/ausklappen. Das Fenster waechst dabei nur so weit, wie
// der Bildschirm Platz hat (notfalls rueckt es nach links); den Rest nimmt
// sich das Panel vom Bildbereich. Beim Zuklappen wird die vorherige
// Fenstergeometrie exakt wiederhergestellt.
procedure TForm1.Panel2Click(Sender: TObject);
var
  wa, wr: TRect;
  want, grow, shift: Integer;
begin
  if not FCodeOpen then
  begin
    FCodeOpen:=True;
    want:=CODE_PANEL_WIDTH-Panel1.Width;
    FCodeGrow:=0;
    FCodeShift:=0;
    if WindowState=wsNormal then
    begin
      wa:=Monitor.WorkareaRect;
      // Echtes Fensterrechteck inkl. Rahmen - BoundsRect zaehlt die
      // Windows-10-Rahmen nicht mit, das Fenster ragte sonst ueber den Rand.
      if LCLIntf.GetWindowRect(Handle, wr)=0 then wr:=BoundsRect;
      grow:=Min(want, Max(0, wa.Right-wr.Right));
      shift:=Min(want-grow, Max(0, wr.Left-wa.Left));
      FCodeShift:=shift;
      FCodeGrow:=grow+shift;
      SetBounds(Left-shift, Top, Width+FCodeGrow, Height);
    end;
    AdjustCodePanel;
    MSourceCode.SetFocus;
  end
  else begin
    FCodeOpen:=False;
    Panel1.Width:=CODE_PANEL_COLLAPSED;
    if (WindowState=wsNormal) and (FCodeGrow>0) then
      SetBounds(Left+FCodeShift, Top, Max(Constraints.MinWidth, Width-FCodeGrow), Height);
    FCodeGrow:=0;
    FCodeShift:=0;
    // Fokus aus dem versteckten Editor nehmen, sonst landen Tasten darin
    ActiveControl:=nil;
  end;
end;

// Breite des offenen Code-Panels an die Fenstergroesse anpassen: nie mehr
// als CODE_PANEL_WIDTH und immer so, dass dem Bild IMAGE_MIN_WIDTH bleiben.
// Sonst kann das Panel (z. B. nach Maximieren/Wiederherstellen oder starkem
// Verkleinern) breiter als das Fenster werden; der Streifen zum Zuklappen
// liegt dann ausserhalb des sichtbaren Bereichs.
procedure TForm1.AdjustCodePanel;
begin
  if FCodeOpen then
    Panel1.Width:=Max(CODE_PANEL_MIN_OPEN, Min(CODE_PANEL_WIDTH, ClientWidth-IMAGE_MIN_WIDTH))
  else
    Panel1.Width:=CODE_PANEL_COLLAPSED;
end;

procedure TForm1.FormResize(Sender: TObject);
begin
  AdjustCodePanel;
end;

procedure TForm1.StatusBar1Click(Sender: TObject);
begin
  with settings do begin
    rotation:=rotation+90;
    if rotation>270 then rotation:=0;
  end;
  UpdateStatusInfo;
  if zpldata<>'' then GetLabelaryData(False, True);
end;

procedure TForm1.BRenderManualClick(Sender: TObject);
var s: string;
begin
  s:=MSourceCode.Text;
  if Trim(s)='' then exit;
  if Length(s)>MAX_ZPL_SIZE then begin
    ShowMessage(Format(rsTextTooLarge,[MAX_ZPL_SIZE div (1024*1024)]));
    exit;
  end;
  zpldata:=s;
  GetLabelaryData(True);
end;

{ ---- TCP-Empfang ---------------------------------------------------------- }

procedure TForm1.AcceptTimerTimer(Sender: TObject);
begin
  if socket=nil then exit;
  // Timer anhalten, solange ein Job verarbeitet wird: StartAccepting kann
  // modale Dialoge enthalten, in denen der Timer sonst erneut feuern wuerde.
  AcceptTimer.Enabled:=False;
  try
    try
      socket.StartAccepting;
    except
      on E: Exception do
        DebugLn('Accept-Fehler: '+E.ClassName+': '+E.Message);
    end;
  finally
    AcceptTimer.Enabled:=socket<>nil;
  end;
end;

procedure TForm1.NothingHappened(Sender: TObject);
begin
  (Sender as TSocketServer).StopAccepting;
end;

procedure TForm1.ReadJetData(Sender: TObject; DataStream: TSocketStream);
var
  buf: array[0..65535] of Byte;
  len, n: LongInt;
  received: string;
  tooLarge: Boolean;
begin
  received:='';
  tooLarge:=False;
  try
    try
      // Ohne Timeout wuerde ein Client, der die Verbindung offen haelt,
      // die gesamte Oberflaeche dauerhaft blockieren.
      DataStream.IOTimeout:=SOCKET_IO_TIMEOUT;
      repeat
        len:=DataStream.Read(buf, SizeOf(buf));
        if len>0 then begin
          n:=Length(received);
          if n+len>MAX_ZPL_SIZE then begin
            tooLarge:=True;
            break;
          end;
          SetLength(received, n+len);
          Move(buf, received[n+1], len);
        end;
      until len<=0;
    finally
      DataStream.Free;
    end;
  except
    on E: Exception do begin
      DebugLn('Empfangsfehler: '+E.ClassName+': '+E.Message);
      exit;
    end;
  end;

  DebugLn(Format('%s: %d Bytes empfangen',[DateTimeToStr(Now),Length(received)]));
  if tooLarge then begin
    ShowMessage(Format(rsJobTooLarge,[MAX_ZPL_SIZE div (1024*1024)]));
    exit;
  end;
  if received='' then exit;   // z. B. Verbindungstest / Portscan

  zpldata:=received;
  if not TBLock.Checked then begin
    MSourceCode.Text:=zpldata;
    TBLock.Checked:=false;     // OnChange des Memos setzt den Lock sonst automatisch
  end;
  if settings.saverawdata then SaveRaw(zpldata);
  GetLabelaryData(True);
end;

{ ---- Ausgabe ---------------------------------------------------------- }

function TForm1.OutputDir: string;
begin
  if settings.savepath='' then
    Result:=''
  else
    Result:=IncludeTrailingPathDelimiter(SetDirSeparators(settings.savepath));
end;

// Speichert alle Etiketten des Jobs: <unixzeit>.png bzw. bei mehreren
// Etiketten <unixzeit>_1.png, <unixzeit>_2.png, ...
procedure TForm1.SavePngs;
var
  base, fileBase, filename: string;
  i, n: Integer;
begin
  base:=OutputDir+IntToStr(DateTimeToUnix(Now));
  for i:=0 to High(FLabels) do
  begin
    if FLabels[i]=nil then continue;
    if Length(FLabels)>1 then
      fileBase:=Format('%s_%d',[base,i+1])
    else
      fileBase:=base;
    // mehrere Jobs in derselben Sekunde duerfen sich nicht ueberschreiben
    filename:=fileBase+'.png';
    n:=1;
    while FileExists(filename) do begin
      filename:=Format('%s-%d.png',[fileBase,n]);
      inc(n);
    end;
    try
      FLabels[i].SaveToFile(filename);   // Originaldaten von Labelary, ohne Neukodierung
    except
      on E: Exception do begin
        ShowMessage(Format(rsSavePngFailed,[filename,E.Message]));
        exit;
      end;
    end;
  end;
end;

procedure TForm1.SaveRaw(const data:string);
var
  fs: TFileStream;
  filename: string;
begin
  filename:=OutputDir+RAW_FILENAME;
  try
    fs:=TFileStream.Create(filename, fmCreate);
    try
      if data<>'' then fs.WriteBuffer(data[1], Length(data));
    finally
      fs.Free;
    end;
  except
    on E: Exception do
      ShowMessage(Format(rsSaveRawFailed,[filename,E.Message]));
  end;
end;

// Raw: der komplette Job geht unveraendert an den Drucker.
// Sonst: jedes Etikett als eigene Seite eines Druckauftrags, im Massstab 1:1.
procedure TForm1.RePrint;
var
  p, i: integer;
  written: Integer;
  pic: TPicture;
  firstPage: Boolean;
begin
  p:=Printer.Printers.IndexOf(settings.printer);
  if p<0 then begin
    ShowMessage(rsPrinterInvalid);
    exit
  end;
  if zpldata='' then begin
    ShowMessage(rsNothingToPrint);
    exit;
  end;
  if (not settings.printraw) and (Length(FLabels)=0) then exit;
  pic:=TPicture.Create;
  try
    try
      Printer.PrinterIndex := p;
      if Printer.Printing then Printer.Abort;
      Printer.Title := 'ZPL-View reprint';
      Printer.RawMode:=settings.printraw;
      Printer.BeginDoc;
      try
        if settings.printraw then
          Printer.Write(zpldata[1], Length(zpldata), written)
        else begin
          firstPage:=True;
          for i:=0 to High(FLabels) do
          begin
            if FLabels[i]=nil then continue;
            FLabels[i].Position:=0;
            pic.LoadFromStream(FLabels[i]);
            if not firstPage then Printer.NewPage;
            firstPage:=False;
            Printer.Canvas.StretchDraw(Classes.Rect(0,0,
              pic.Width*Printer.XDPI div settings.resolution,
              pic.Height*Printer.YDPI div settings.resolution),
              pic.Graphic);
          end;
        end;
      finally
        Printer.EndDoc;
      end;
    except
      on E: Exception do
        ShowMessage(Format(rsPrintFailed,[E.Message]));
    end;
  finally
    pic.Free;
  end;
end;

{ ---- Labelary ---------------------------------------------------------- }

// Antwortkörper als Klartext - Labelary meldet Fehler als reinen Text
function ResponseAsText(S: TMemoryStream; MaxLen: Integer = 2000): string;
var n: Integer;
begin
  Result:='';
  if (S=nil) or (S.Size=0) then exit;
  n:=S.Size;
  if n>MaxLen then n:=MaxLen;
  SetString(Result, PAnsiChar(S.Memory), n);
  Result:=Trim(Result);
  if S.Size>MaxLen then Result:=Result+' ...';
end;

// Vollständigkeitsprüfung: PNG-Signatur am Anfang, IEND-Chunk am Ende.
// Fängt abgeschnittene Antworten ab, bevor der zlib-Dekoder mit einem
// nichtssagenden 'data error' aussteigt.
function IsCompletePng(S: TMemoryStream): Boolean;
const
  PNG_SIG : array[0..7] of Byte = ($89,$50,$4E,$47,$0D,$0A,$1A,$0A);
  PNG_END : array[0..7] of Byte = ($49,$45,$4E,$44,$AE,$42,$60,$82);
var head,tail: array[0..7] of Byte;
begin
  Result:=False;
  if (S=nil) or (S.Size<16) then exit;
  S.Position:=0;
  S.Read(head,8);
  S.Position:=S.Size-8;
  S.Read(tail,8);
  S.Position:=0;
  Result:=(CompareByte(head,PNG_SIG,8)=0) and (CompareByte(tail,PNG_END,8)=0);
end;

// Rohantwort wegschreiben, damit ein Fehlerfall nachträglich analysierbar ist
function DumpResponse(S: TMemoryStream): string;
begin
  Result:=IncludeTrailingPathDelimiter(GetTempDir)+
          'zplview_response_'+FormatDateTime('yyyymmdd_hhnnss',Now)+'.bin';
  try
    S.Position:=0;
    S.SaveToFile(Result);
    S.Position:=0;
  except
    Result:='';
  end;
end;

// Holt das PNG des Etiketts Nr. Index (0-basiert) aus zpldata von Labelary.
// Liefert False und eine Fehlermeldung, wenn kein vollstaendiges PNG kam.
function TForm1.FetchLabelaryPng(Index: Integer; PngData: TMemoryStream;
  out LabelCount: Integer; out ErrorMsg: string): Boolean;
var
  Client: TFPHTTPClient;
  PostData: TMemoryStream;
  URL, dpi, retry, dumpfile: string;
  FmtSet: TFormatSettings;
  attempt, wait: Integer;
begin
  Result:=False;
  ErrorMsg:='';
  LabelCount:=1;
  URL:='';

  if not InitSSLInterface then begin
    ErrorMsg:=rsSslMissing;
    exit;
  end;

  case settings.resolution of
    152: dpi:='6dpmm';
    203: dpi:='8dpmm';
    300: dpi:='12dpmm';
    600: dpi:='24dpmm';
  else
    dpi:='8dpmm';
  end;
  FmtSet := DefaultFormatSettings;
  FmtSet.DecimalSeparator := '.';
  URL:=Format('https://api.labelary.com/v1/printers/%s/labels/%sx%s/%d/',
              [dpi, FloatToStr(settings.width,FmtSet), FloatToStr(settings.height,FmtSet), Index]);

  Client := TFPHTTPClient.Create(nil);
  PostData := TMemoryStream.Create;
  try
    Client.AllowRedirect := True;
    Client.ConnectTimeout := HTTP_CONNECT_TIMEOUT;
    Client.IOTimeout := HTTP_IO_TIMEOUT;
    if zpldata<>'' then PostData.WriteBuffer(zpldata[1],Length(zpldata));
    Client.RequestBody:=PostData;
    Client.AddHeader('Accept','image/png');
    Client.AddHeader('X-Rotation',IntToStr(settings.rotation));

    // Beim Abruf aller Etiketten eines Jobs kann Labelarys Ratenlimit
    // greifen (HTTP 429) - dann kurz warten und erneut versuchen.
    attempt:=0;
    repeat
      inc(attempt);
      PngData.Clear;
      PostData.Position := 0;
      try
        Client.Post(URL,PngData);
      except
        on E: Exception do begin
          ErrorMsg:=Format(rsConnectFailed,[E.ClassName,E.Message,URL]);
          exit;
        end;
      end;
      if (Client.ResponseStatusCode<>429) or (attempt>RATE_LIMIT_RETRIES) then break;
      wait:=StrToIntDef(TFPHTTPClient.GetHeader(Client.ResponseHeaders,'Retry-After'),1);
      if wait<1 then wait:=1;
      if wait>RATE_LIMIT_MAX_WAIT then wait:=RATE_LIMIT_MAX_WAIT;
      Sleep(wait*1000);
    until False;
    PngData.Position := 0;

    // 1) HTTP-Fehler: Labelarys Klartextmeldung immer vollständig zeigen
    if Client.ResponseStatusCode<>200 then begin
      ErrorMsg:=ResponseAsText(PngData);
      if ErrorMsg='' then
        ErrorMsg:=Format(rsNoMessage,[Client.ResponseStatusText]);
      retry:=TFPHTTPClient.GetHeader(Client.ResponseHeaders,'Retry-After');
      if retry<>'' then
        ErrorMsg:=ErrorMsg+LineEnding+LineEnding+Format(rsRetryAfter,[retry]);
      ErrorMsg:=Format(rsLabelaryHttpError,[Client.ResponseStatusCode,ErrorMsg]);
      exit;
    end;

    // Labelary rendert nur das angeforderte Etikett und meldet die
    // Gesamtzahl der Etiketten im Header X-Total-Count.
    LabelCount:=StrToIntDef(TFPHTTPClient.GetHeader(Client.ResponseHeaders,'X-Total-Count'),1);
  finally
    PostData.Free;
    Client.Free;
  end;

  // 2) HTTP 200, aber keine vollständige PNG-Datei
  if not IsCompletePng(PngData) then begin
    dumpfile:=DumpResponse(PngData);
    ErrorMsg:=Format(rsIncompletePng,[PngData.Size]);
    if PngData.Size>0 then
      ErrorMsg:=ErrorMsg+LineEnding+LineEnding+rsResponseStart+LineEnding+
                ResponseAsText(PngData,200);
    if dumpfile<>'' then
      ErrorMsg:=ErrorMsg+LineEnding+LineEnding+Format(rsRawDataFile,[dumpfile]);
    exit;
  end;
  PngData.Position := 0;
  Result:=True;
end;

{ ---- Etiketten eines Jobs ---------------------------------------------------- }

procedure TForm1.ClearLabels;
var i: Integer;
begin
  for i:=0 to High(FLabels) do
    FreeAndNil(FLabels[i]);
  SetLength(FLabels,0);
  FLabelIndex:=0;
end;

// Alle Etiketten werden nur gebraucht, wenn sie gespeichert oder als Bild
// gedruckt werden. Beim Raw-Druck geht ohnehin der komplette Job raus.
function TForm1.NeedsAllLabels: Boolean;
begin
  Result:=settings.save or (settings.print and not settings.printraw);
end;

// Laedt Etikett Index in den Zwischenspeicher, falls noch nicht vorhanden.
// Der erste Abruf eines Jobs legt ueber X-Total-Count die Anzahl fest.
function TForm1.LoadLabel(Index: Integer; out ErrorMsg: string): Boolean;
var
  png: TMemoryStream;
  count: Integer;
begin
  ErrorMsg:='';
  if (Index>=0) and (Index<Length(FLabels)) and (FLabels[Index]<>nil) then
    exit(True);
  png:=TMemoryStream.Create;
  if not FetchLabelaryPng(Index, png, count, ErrorMsg) then begin
    png.Free;
    exit(False);
  end;
  if count<1 then count:=1;
  if Length(FLabels)=0 then SetLength(FLabels,count);
  if Index>High(FLabels) then SetLength(FLabels,Index+1);
  FreeAndNil(FLabels[Index]);
  FLabels[Index]:=png;
  Result:=True;
end;

// Zeigt ein bereits geladenes Etikett an
function TForm1.DisplayLabel(Index: Integer): Boolean;
var dumpfile, errormsg: string;
begin
  Result:=False;
  if (Index<0) or (Index>High(FLabels)) or (FLabels[Index]=nil) then exit;
  FLabels[Index].Position:=0;
  try
    Image1.Picture.LoadFromStream(FLabels[Index]);
  except
    on E: Exception do begin
      Image1.Picture.Clear;
      dumpfile:=DumpResponse(FLabels[Index]);
      errormsg:=Format(rsPngDecodeFailed,[E.ClassName,E.Message,FLabels[Index].Size]);
      if dumpfile<>'' then
        errormsg:=errormsg+LineEnding+LineEnding+Format(rsRawDataFile,[dumpfile]);
      ShowMessage(errormsg);
      exit;
    end;
  end;
  FLabelIndex:=Index;
  UpdateLabelNav;
  Result:=True;
end;

procedure TForm1.UpdateLabelNav;
var n: Integer;
begin
  n:=Length(FLabels);
  PanelNav.Visible:=n>1;
  LLabelPos.Caption:=Format(rsLabelPos,[FLabelIndex+1,n]);
  BLabelPrev.Enabled:=FLabelIndex>0;
  BLabelNext.Enabled:=FLabelIndex<n-1;
end;

// Blaettern: zeigt nur an - kein erneutes Speichern/Drucken, kein Jobzaehler
procedure TForm1.GotoLabel(Index: Integer);
var errormsg: string;
    ok: Boolean;
begin
  if FBusy or (Index<0) or (Index>High(FLabels)) or (Index=FLabelIndex) then exit;
  FBusy:=True;
  try
    Screen.Cursor:=crHourGlass;
    try
      ok:=LoadLabel(Index, errormsg);
    finally
      Screen.Cursor:=crDefault;
    end;
    if ok then
      DisplayLabel(Index)
    else
      ShowMessage(Format(rsLabelFailed,[Index+1,Length(FLabels),errormsg]));
  finally
    FBusy:=False;
  end;
end;

// Rendert zpldata. AOutput: zusaetzlich speichern/drucken (neuer Job).
// AKeepIndex: angezeigtes Etikett beibehalten (z. B. nach Rotation).
procedure TForm1.GetLabelaryData(AOutput: Boolean; AKeepIndex: Boolean = False);
var
  errormsg: string;
  idx, i: Integer;
  ok: Boolean;
begin
  if FBusy or (zpldata='') then exit;
  idx:=0;
  if AKeepIndex then idx:=FLabelIndex;
  FBusy:=True;
  try
    ClearLabels;
    UpdateLabelNav;
    Image1.Picture.Clear;
    // Sofort neu zeichnen, ohne die Nachrichtenschleife zu pumpen
    // (Application.ProcessMessages haette hier Reentrancy ermoeglicht).
    Image1.Update;

    Screen.Cursor:=crHourGlass;
    try
      // Etikett 1 liefert auch die Anzahl der Etiketten im Job
      ok:=LoadLabel(0, errormsg);
      if ok and (idx>0) then
        if (idx>High(FLabels)) or not LoadLabel(idx, errormsg) then idx:=0;
    finally
      Screen.Cursor:=crDefault;
    end;
    if not ok then begin
      ShowMessage(errormsg);
      exit;
    end;
    if not DisplayLabel(idx) then exit;

    inc(jobCnt);
    StatusBar1.Panels[0].Text:=Format('#%d - %s',[jobCnt,DateTimeToStr(Now)]);
    if not AOutput then exit;

    // Fuer Speichern/Bilddruck die restlichen Etiketten nachladen.
    // Schlaegt eines fehl, wird gar nichts ausgegeben (kein halber Job).
    if NeedsAllLabels and (Length(FLabels)>1) then
    begin
      Screen.Cursor:=crHourGlass;
      try
        for i:=0 to High(FLabels) do
        begin
          if FLabels[i]<>nil then continue;
          StatusBar1.Panels[0].Text:=Format(rsLabelLoading,[i+1,Length(FLabels)]);
          StatusBar1.Update;
          if not LoadLabel(i, errormsg) then begin
            Screen.Cursor:=crDefault;
            StatusBar1.Panels[0].Text:=Format('#%d - %s',[jobCnt,DateTimeToStr(Now)]);
            ShowMessage(Format(rsLabelFailed,[i+1,Length(FLabels),errormsg])+
                        LineEnding+LineEnding+rsOutputAborted);
            exit;
          end;
        end;
      finally
        Screen.Cursor:=crDefault;
      end;
      StatusBar1.Panels[0].Text:=Format('#%d - %s',[jobCnt,DateTimeToStr(Now)]);
    end;

    if settings.save then SavePngs;
    if settings.print then RePrint;
  finally
    FBusy:=False;
  end;
end;

{ ---- Einstellungen ---------------------------------------------------------- }

procedure TForm1.LoadSettings;
var
  INI: TINIFile;
begin
  try
    INI := TINIFile.Create(inifile);
    try
      with settings do begin
        resolution :=INI.ReadInteger('SETTINGS','resolution',resolution);
        rotation :=INI.ReadInteger('SETTINGS','rotation',rotation);
        width :=INI.ReadFloat('SETTINGS','width',width);
        height :=INI.ReadFloat('SETTINGS','height',height);
        save := INI.ReadBool('SETTINGS','save',save);
        savepath:= INI.ReadString('SETTINGS','savepath',savepath);
        print := INI.ReadBool('SETTINGS','print',print);
        printraw := INI.ReadBool('SETTINGS','printraw',printraw);
        printer:=INI.ReadString('SETTINGS','printer',printer);
        executescript := INI.ReadBool('SETTINGS','executescript',executescript);
        saverawdata := INI.ReadBool('SETTINGS','saverawdata',saverawdata);
        scriptpath:=INI.ReadString('SETTINGS','scriptpath',scriptpath);
        tcpport:=INI.ReadInteger('SETTINGS','tcpport',tcpport);
        bindadr:=INI.ReadString('SETTINGS','bindadr',bindadr);
      end;
    finally
      INI.Free;
    end;
  except
    on E: Exception do
      DebugLn('INI konnte nicht gelesen werden: '+E.Message);
  end;
  SanitizeSettings;
end;

// Ungueltige Werte aus einer (evtl. von Hand bearbeiteten) INI abfangen
procedure TForm1.SanitizeSettings;
begin
  with settings do begin
    if not IsValidResolution(resolution) then resolution:=203;
    if not IsValidRotation(rotation) then rotation:=0;
    if not IsValidLabelSize(width) then width:=4.0;
    if not IsValidLabelSize(height) then height:=3.0;
    if not IsValidPort(tcpport) then tcpport:=9100;
    if not IsValidIPv4(bindadr) then bindadr:='0.0.0.0';
  end;
end;

procedure TForm1.SaveSettings;
var
  INI: TINIFile;
begin
  try
    INI := TINIFile.Create(inifile);
    try
      with settings do begin
        INI.WriteInteger('SETTINGS','resolution',resolution);
        INI.WriteInteger('SETTINGS','rotation',rotation);
        INI.WriteFloat('SETTINGS','width',width);
        INI.WriteFloat('SETTINGS','height',height);
        INI.WriteBool('SETTINGS','save',save);
        INI.WriteString('SETTINGS','savepath',savepath);
        INI.WriteBool('SETTINGS','print',print);
        INI.WriteBool('SETTINGS','printraw',printraw);
        INI.WriteString('SETTINGS','printer',printer);
        INI.WriteBool('SETTINGS','executescript',executescript);
        INI.WriteBool('SETTINGS','saverawdata',saverawdata);
        INI.WriteString('SETTINGS','scriptpath',scriptpath);
        INI.WriteInteger('SETTINGS','tcpport',tcpport);
        INI.WriteString('SETTINGS','bindadr',bindadr);
      end;
    finally
      INI.Free;
    end;
  except
    on E: Exception do
      ShowMessage(Format(rsSaveSettingsFailed,[inifile,E.Message]));
  end;
end;

procedure TForm1.ResetSettings;
begin
  with settings do begin
    resolution :=203;
    rotation := 0;
    width:=4.0;
    height:=3.0;
    save := false;
    savepath:='';
    print:=false;
    printraw:=false;
    printer:='';
    executescript:=false;
    saverawdata:=false;
    scriptpath:='';
    tcpport:=9100;
    bindadr:='0.0.0.0';
  end;
end;

end.
