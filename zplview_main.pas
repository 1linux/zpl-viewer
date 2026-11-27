unit zplview_main;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs, Menus, ExtCtrls,
  StdCtrls, ComCtrls, Sockets, ssockets, fphttpclient, openssl, opensslsockets,
  zplview_settings, dateutils,
  INIFiles, Printers, lazlogger, DefaultTranslator;

const
  MAX_ZPL_SIZE         = 4*1024*1024; // Obergrenze fuer einen ZPL-Job (Bytes)
  SOCKET_IO_TIMEOUT    = 5000;        // ms ohne Daten, danach gilt der Job als komplett
  HTTP_CONNECT_TIMEOUT = 10000;       // ms
  HTTP_IO_TIMEOUT      = 30000;       // ms
  ACCEPT_IDLE_TIMEOUT  = 20;          // ms, die ein Timer-Tick im accept() wartet
  RULER_GRIP           = 15;          // Groesse des Lineal-Anfassers (Pixel)
  RAW_FILENAME         = 'rawdata.txt';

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
  rsLabelOfTotal      = '  [1/%d]';
  rsSaveSettingsFailed= 'Einstellungen konnten nicht gespeichert werden:'+LineEnding+'%s'+LineEnding+'%s';

type
  TRulerKind = (rkNone, rkVertical, rkHorizontal);

  TRuler = record
    Kind: TRulerKind;
    Pos : Integer;   // in Bildpunkten des Etiketts, unabhaengig von der Zoomstufe
  end;

  { TForm1 }

  TForm1 = class(TForm)
    BRenderManual: TButton;
    Image1: TImage;
    MainMenu1: TMainMenu;
    MSourceCode: TMemo;
    MenuItem1: TMenuItem;
    MenuItem2: TMenuItem;
    MenuItem3: TMenuItem;
    AcceptTimer: TTimer;
    Panel1: TPanel;
    Panel2: TPanel;
    Shape1: TShape;
    StatusBar1: TStatusBar;
    TBLock: TToggleBox;
    procedure AcceptTimerTimer(Sender: TObject);
    procedure BRenderManualClick(Sender: TObject);
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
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
    function  StartServer(const ABindAdr: string; APort: Integer): Boolean;
    procedure StopServer;
    procedure ReadJetData(Sender: TObject; DataStream: TSocketStream);
    procedure GetLabelaryData;
    function  FetchLabelaryPng(PngData: TMemoryStream; out LabelCount: Integer;
                               out ErrorMsg: string): Boolean;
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
    procedure SavePng;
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

function  TForm1.IniFileName():string;
var i:string;
begin
  i:=ChangeFileExt(ExtractFileName(Application.ExeName),'.ini');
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
  Panel1.Width:=15;

  inifile:=IniFileName();
  ResetSettings;
  LoadSettings;

  StartServer(settings.bindadr, settings.tcpport);
  UpdateStatusInfo;
end;

procedure TForm1.FormDestroy(Sender: TObject);
begin
  StopServer;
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
  if zpldata<>'' then GetLabelaryData;
end;

procedure TForm1.MenuItem3Click(Sender: TObject);
begin
  Close;
end;

procedure TForm1.MSourceCodeChange(Sender: TObject);
begin
  TBLock.Checked:=(MSourceCode.Lines.Count > 3);
end;

procedure TForm1.Panel2Click(Sender: TObject);
begin
  if Panel1.Width<50 then begin
    Form1.Width:=Form1.Width + Form1.Width;
    Panel1.Width:=Panel1.Width + (Form1.Width div 2);
  end
  else begin
    Form1.Width:=Form1.Width div 2;
    Panel1.Width:=15;
  end
end;

procedure TForm1.StatusBar1Click(Sender: TObject);
begin
  with settings do begin
    rotation:=rotation+90;
    if rotation>270 then rotation:=0;
  end;
  UpdateStatusInfo;
  if zpldata<>'' then GetLabelaryData;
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
  GetLabelaryData;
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
  GetLabelaryData;
end;

{ ---- Ausgabe ---------------------------------------------------------- }

function TForm1.OutputDir: string;
begin
  if settings.savepath='' then
    Result:=''
  else
    Result:=IncludeTrailingPathDelimiter(SetDirSeparators(settings.savepath));
end;

procedure TForm1.SavePng;
var
  base, filename: string;
  n: Integer;
begin
  base:=OutputDir+IntToStr(DateTimeToUnix(Now));
  filename:=base+'.png';
  n:=1;
  // mehrere Jobs in derselben Sekunde duerfen sich nicht ueberschreiben
  while FileExists(filename) do begin
    filename:=Format('%s_%d.png',[base,n]);
    inc(n);
  end;
  try
    Image1.Picture.SaveToFile(filename);
  except
    on E: Exception do
      ShowMessage(Format(rsSavePngFailed,[filename,E.Message]));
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

procedure TForm1.RePrint;
var
  p:integer;
  written: Integer;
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
  if (not settings.printraw) and (Image1.Picture.Graphic=nil) then exit;
  try
    Printer.PrinterIndex := p;
    if Printer.Printing then Printer.Abort;
    Printer.Title := 'ZPL-View reprint';
    Printer.RawMode:=settings.printraw;
    Printer.BeginDoc;
    try
      if settings.printraw then
        Printer.Write(zpldata[1], Length(zpldata), written)
      else
        Printer.Canvas.StretchDraw(Classes.Rect(0,0,
          Image1.Picture.Graphic.Width*Printer.XDPI div settings.resolution,
          Image1.Picture.Graphic.Height*Printer.YDPI div settings.resolution),
          Image1.Picture.Graphic);
    finally
      Printer.EndDoc;
    end;
  except
    on E: Exception do
      ShowMessage(Format(rsPrintFailed,[E.Message]));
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

// Holt das PNG fuer zpldata von Labelary. Liefert False und eine
// Fehlermeldung, wenn kein darstellbares PNG empfangen wurde.
function TForm1.FetchLabelaryPng(PngData: TMemoryStream; out LabelCount: Integer;
  out ErrorMsg: string): Boolean;
var
  Client: TFPHTTPClient;
  PostData: TMemoryStream;
  URL, dpi, retry, dumpfile: string;
  FmtSet: TFormatSettings;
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
  URL:=Format('https://api.labelary.com/v1/printers/%s/labels/%sx%s/0/',
              [dpi, FloatToStr(settings.width,FmtSet), FloatToStr(settings.height,FmtSet)]);

  Client := TFPHTTPClient.Create(nil);
  PostData := TMemoryStream.Create;
  try
    try
      Client.AllowRedirect := True;
      Client.ConnectTimeout := HTTP_CONNECT_TIMEOUT;
      Client.IOTimeout := HTTP_IO_TIMEOUT;
      if zpldata<>'' then PostData.WriteBuffer(zpldata[1],Length(zpldata));
      PostData.Position := 0;
      Client.RequestBody:=PostData;
      Client.AddHeader('Accept','image/png');
      Client.AddHeader('X-Rotation',IntToStr(settings.rotation));
      Client.Post(URL,PngData);
    except
      on E: Exception do begin
        ErrorMsg:=Format(rsConnectFailed,[E.ClassName,E.Message,URL]);
        exit;
      end;
    end;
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

    // Labelary rendert nur das angeforderte Etikett (Index 0) und meldet
    // die Gesamtzahl im Header X-Total-Count.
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

  // 3) PNG ist vollständig - Dekodierfehler trotzdem sauber melden
  PngData.Position := 0;
  try
    Image1.Picture.LoadFromStream(PngData);
  except
    on E: Exception do begin
      dumpfile:=DumpResponse(PngData);
      ErrorMsg:=Format(rsPngDecodeFailed,[E.ClassName,E.Message,PngData.Size]);
      if dumpfile<>'' then
        ErrorMsg:=ErrorMsg+LineEnding+LineEnding+Format(rsRawDataFile,[dumpfile]);
      exit;
    end;
  end;
  Result:=True;
end;

procedure TForm1.GetLabelaryData;
var
  PngData: TMemoryStream;
  errormsg, status: string;
  labelCount: Integer;
  ok: Boolean;
begin
  if FBusy or (zpldata='') then exit;
  FBusy:=True;
  PngData := TMemoryStream.Create;
  try
    Image1.Picture.Clear;
    // Sofort neu zeichnen, ohne die Nachrichtenschleife zu pumpen
    // (Application.ProcessMessages haette hier Reentrancy ermoeglicht).
    Image1.Update;

    Screen.Cursor:=crHourGlass;
    try
      ok:=FetchLabelaryPng(PngData, labelCount, errormsg);
    finally
      Screen.Cursor:=crDefault;
    end;
    if not ok then begin
      ShowMessage(errormsg);
      exit;
    end;

    inc(jobCnt);
    status:=Format('#%d - %s',[jobCnt,DateTimeToStr(Now)]);
    if labelCount>1 then status:=status+Format(rsLabelOfTotal,[labelCount]);
    StatusBar1.Panels[0].Text:=status;

    if settings.save then SavePng;
    if settings.print then RePrint;
  finally
    PngData.Free;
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
