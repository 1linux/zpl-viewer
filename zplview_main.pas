unit zplview_main;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs, Menus, ExtCtrls,
  StdCtrls, ComCtrls, Sockets, ssockets, fphttpclient, openssl, opensslsockets,
  zplview_settings, zplview_ipc, dateutils,
  INIFiles, Printers, lazlogger, DefaultTranslator, LCLType, LCLIntf, Math,
  Clipbrd, InterfaceBase, LazUTF8, LCLStrConsts, Buttons,
  fileinfo{$IFDEF WINDOWS}, winpeimagereader{$ENDIF};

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
  HISTORY_MAX          = 1000;        // hoechstens so viele Jobs im Verlauf
  HISTORY_EXT          = '.zpl';
  LABELARY_PUBLIC_URL  = 'https://api.labelary.com/v1/';
  PROJECT_URL          = 'https://github.com/1linux/zpl-viewer';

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
  rsJobPos            = '%s  (%d/%d)';
  rsHistoryCount      = 'Verlauf: %d Jobs';
  rsHistoryClearConfirm = 'Den gesamten Verlauf (%d Jobs) löschen?';
  rsHistoryLoadFailed = 'Job aus dem Verlauf konnte nicht gelesen werden:'+LineEnding+'%s'+LineEnding+'%s';
  rsNotZpl            = '"%s" enthält keinen erkennbaren ZPL-Code (^XA ... ^XZ).';
  rsFileTooLarge      = '"%s" ist größer als %d MB.';
  rsOpenFailed        = 'Datei konnte nicht gelesen werden:'+LineEnding+'%s'+LineEnding+'%s';
  rsSaveZplFailed     = 'ZPL-Code konnte nicht gespeichert werden:'+LineEnding+'%s'+LineEnding+'%s';
  rsFilterOpen        = 'Alle Dateien (*.*)|*.*|ZPL-Dateien (*.zpl;*.prn;*.txt)|*.zpl;*.prn;*.txt';
  rsFilterSave        = 'ZPL-Dateien (*.zpl)|*.zpl|Alle Dateien (*.*)|*.*';
  rsMousePos          = 'X %d  Y %d';
  rsHistoryTitle      = 'Verlauf';
  rsHistorySearchHint = 'Suchen nach Datum, Uhrzeit oder Text ...';
  rsPinOff            = 'Fenster immer im Vordergrund halten';
  rsPinOn             = 'Immer im Vordergrund (aktiv) - klicken zum Lösen';

type
  TRulerKind = (rkNone, rkVertical, rkHorizontal);

  TRuler = record
    Kind: TRulerKind;
    Pos : Integer;   // in Bildpunkten des Etiketts, unabhaengig von der Zoomstufe
  end;

  { Rote Fehler-Sprechblase im Bildbereich statt modalem Dialog: blockiert
    nichts, verschwindet nach 10 s (nicht solange die Maus darauf steht),
    per Klick oder mit Esc. }
  TErrorBubble = class(TCustomControl)
  private
    FTimer: TTimer;
    FText : string;
    FArea : TRect;
    procedure TimerTick(Sender: TObject);
    procedure Layout;
  protected
    procedure Paint; override;
    procedure Click; override;
  public
    constructor Create(AOwner: TComponent); override;
    procedure ShowError(const AText: string; const AArea: TRect);
    procedure Reposition(const AArea: TRect);
    procedure Dismiss;
  end;

  { TForm1 }

  TForm1 = class(TForm)
    BJobNext: TButton;
    BJobPrev: TButton;
    BLabelNext: TButton;
    BLabelPrev: TButton;
    BRenderManual: TButton;
    Image1: TImage;
    LJobPos: TLabel;
    LLabelPos: TLabel;
    MainMenu1: TMainMenu;
    MIClearHistory: TMenuItem;
    MICopyImage: TMenuItem;
    MIHistory: TMenuItem;
    MIOpen: TMenuItem;
    MISaveAs: TMenuItem;
    MISep1: TMenuItem;
    MISep2: TMenuItem;
    MSourceCode: TMemo;
    MenuItem1: TMenuItem;
    MenuItem2: TMenuItem;
    MenuItem3: TMenuItem;
    AcceptTimer: TTimer;
    Panel1: TPanel;
    Panel2: TPanel;
    PanelNav: TPanel;
    SBPin: TSpeedButton;
    Shape1: TShape;
    StatusBar1: TStatusBar;
    TBLock: TToggleBox;
    procedure AcceptTimerTimer(Sender: TObject);
    procedure BJobNextClick(Sender: TObject);
    procedure BJobPrevClick(Sender: TObject);
    procedure BLabelNextClick(Sender: TObject);
    procedure BLabelPrevClick(Sender: TObject);
    procedure BRenderManualClick(Sender: TObject);
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure FormDropFiles(Sender: TObject; const FileNames: array of String);
    procedure FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure FormResize(Sender: TObject);
    procedure Image1DragDrop(Sender, Source: TObject; X, Y: Integer);
    procedure Image1DragOver(Sender, Source: TObject; X, Y: Integer;
      State: TDragState; var Accept: Boolean);
    procedure Image1MouseLeave(Sender: TObject);
    procedure Image1MouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure Image1Paint(Sender: TObject);
    procedure MenuItem2Click(Sender: TObject);
    procedure MenuItem3Click(Sender: TObject);
    procedure MIClearHistoryClick(Sender: TObject);
    procedure MICopyImageClick(Sender: TObject);
    procedure MIHistoryClick(Sender: TObject);
    procedure MIOpenClick(Sender: TObject);
    procedure MISaveAsClick(Sender: TObject);
    procedure MSourceCodeChange(Sender: TObject);
    procedure Panel2Click(Sender: TObject);
    procedure Shape1EndDrag(Sender, Target: TObject; X, Y: Integer);
    procedure Shape1MouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure Shape1MouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure Shape1StartDrag(Sender: TObject; var DragObject: TDragObject);
    procedure StatusBar1Click(Sender: TObject);
    procedure SBPinClick(Sender: TObject);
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
    FHistory  : TStringList;   // Verlauf: Dateinamen der gespeicherten Jobs, alt -> neu
    FHistIndex: Integer;       // angezeigter Job im Verlauf, -1 = keiner
    FUserAgent: string;        // User-Agent fuer Labelary-Anfragen
    FStayOnTop: Boolean;       // Fenster "angepinnt" (immer im Vordergrund)
    FPendingFiles: TStringList; // per Aufruf uebergebene Dateien, warten aufs Laden
    FErrorBubble: TErrorBubble;
    procedure ShowError(const Msg: string);
    procedure Image1Resize(Sender: TObject);
    procedure ApplyStayOnTop;
    procedure OpenStartupFile(Data: PtrInt);
    procedure IpcFileReceived(const FileName: string);
    procedure IpcActivate;
    procedure ProcessPendingFiles(Data: PtrInt);
    function  HistoryDir: string;
    function  HistoryTime(const FileName: string): TDateTime;
    procedure LoadHistory;
    procedure AddToHistory(const data: string);
    procedure PruneHistory;
    procedure GotoJob(Index: Integer);
    function  LabelaryBaseUrl: string;
    procedure LabelSizeInches(out W, H: Double);
    procedure OpenZplFile(const FileName: string; AForce: Boolean = False);
    procedure FlashTaskbar;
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

{$IFDEF WINDOWS}
// Nur diese eine Funktion aus user32 - die komplette Windows-Unit wuerde
// Namen wie DeleteFile ueberdecken.
type
  TFlashWInfoRec = record
    cbSize   : LongWord;
    hwnd     : THandle;
    dwFlags  : LongWord;
    uCount   : LongWord;
    dwTimeout: LongWord;
  end;
const
  FLASHW_ALL       = $00000003;
  FLASHW_TIMERNOFG = $0000000C;
function FlashWindowEx(var pfwi: TFlashWInfoRec): LongBool; stdcall;
  external 'user32' name 'FlashWindowEx';
{$ENDIF}

{ ---- TErrorBubble ---------------------------------------------------------- }

const
  BUBBLE_BG      = $002828C8;   // RGB(200,40,40)
  BUBBLE_BORDER  = $00141496;   // RGB(150,20,20)
  BUBBLE_TIMEOUT = 10000;       // ms bis zum Ausblenden
  BUBBLE_MAXW    = 560;         // Hoechstbreite (96 dpi)
  BUBBLE_PAD     = 10;          // Innenabstand (96 dpi)
  BUBBLE_MARGIN  = 12;          // Abstand zum Rand des Bildbereichs (96 dpi)
  BUBBLE_CLOSE   = '×';

constructor TErrorBubble.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  Visible:=False;
  Cursor:=crHandPoint;
  Font.Color:=clWhite;
  Font.Size:=10;
  FTimer:=TTimer.Create(Self);
  FTimer.Enabled:=False;
  FTimer.OnTimer:=@TimerTick;
end;

// Groesse aus dem umbrochenen Text, unten mittig im Bildbereich
procedure TErrorBubble.Layout;
var
  pad, margin, closeW, W, H, areaW, areaH: Integer;
  R: TRect;
begin
  pad:=Scale96ToForm(BUBBLE_PAD);
  margin:=Scale96ToForm(BUBBLE_MARGIN);
  areaW:=FArea.Right-FArea.Left;
  areaH:=FArea.Bottom-FArea.Top;
  Canvas.Font:=Font;
  closeW:=Canvas.TextWidth(BUBBLE_CLOSE)+pad;
  W:=Min(Scale96ToForm(BUBBLE_MAXW), areaW-2*margin);
  if W<Scale96ToForm(150) then W:=Max(areaW, Scale96ToForm(150));
  R:=Rect(0, 0, W-2*pad-closeW, 0);
  DrawText(Canvas.Handle, PChar(FText), Length(FText), R,
           DT_CALCRECT or DT_WORDBREAK or DT_NOPREFIX);
  H:=R.Bottom+2*pad;
  if H>areaH-2*margin then H:=Max(areaH-2*margin, 2*pad+Canvas.TextHeight('X'));
  SetBounds(FArea.Left+(areaW-W) div 2, FArea.Bottom-margin-H, W, H);
end;

procedure TErrorBubble.Paint;
var
  pad, radius, closeW: Integer;
  R: TRect;
begin
  pad:=Scale96ToForm(BUBBLE_PAD);
  radius:=Scale96ToForm(12);
  // Ecken ausserhalb der Rundung in Hintergrundfarbe
  Canvas.Brush.Style:=bsSolid;
  if Parent<>nil then Canvas.Brush.Color:=Parent.GetColorResolvingParent
                 else Canvas.Brush.Color:=clBtnFace;
  Canvas.FillRect(0, 0, Width, Height);
  Canvas.Brush.Color:=BUBBLE_BG;
  Canvas.Pen.Color:=BUBBLE_BORDER;
  Canvas.RoundRect(0, 0, Width, Height, radius, radius);

  Canvas.Font:=Font;
  Canvas.Brush.Style:=bsClear;
  closeW:=Canvas.TextWidth(BUBBLE_CLOSE);
  Canvas.TextOut(Width-pad-closeW, pad, BUBBLE_CLOSE);
  R:=Rect(pad, pad, Width-2*pad-closeW, Height-pad);
  DrawText(Canvas.Handle, PChar(FText), Length(FText), R,
           DT_WORDBREAK or DT_NOPREFIX or DT_END_ELLIPSIS);
end;

procedure TErrorBubble.ShowError(const AText: string; const AArea: TRect);
begin
  FText:=AText;
  FArea:=AArea;
  Layout;
  Visible:=True;
  BringToFront;
  Invalidate;
  FTimer.Enabled:=False;
  FTimer.Interval:=BUBBLE_TIMEOUT;
  FTimer.Enabled:=True;
end;

procedure TErrorBubble.Reposition(const AArea: TRect);
begin
  FArea:=AArea;
  if Visible then begin
    Layout;
    Invalidate;
  end;
end;

procedure TErrorBubble.Dismiss;
begin
  FTimer.Enabled:=False;
  Visible:=False;
end;

procedure TErrorBubble.Click;
begin
  inherited Click;
  Dismiss;
end;

procedure TErrorBubble.TimerTick(Sender: TObject);
begin
  // Wer gerade liest (Maus auf der Blase), wird nicht unterbrochen
  if Visible and PtInRect(Rect(0,0,Width,Height), ScreenToClient(Mouse.CursorPos)) then begin
    FTimer.Interval:=1000;
    exit;
  end;
  Dismiss;
end;

type
  { Kleines Suchfenster fuer den Verlauf: Suchfeld + Liste, neueste oben.
    Wird zur Laufzeit erzeugt (kein eigenes Formular/lfm noetig). }
  TJobPicker = class(TForm)
  private
    FEdit: TEdit;
    FList: TListBox;
    FAll: TStringList;       // alle Eintraege; Objects = Index in FHistory
    procedure FilterChange(Sender: TObject);
    procedure ListDblClick(Sender: TObject);
    procedure EditKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
  public
    constructor CreatePicker(AOwner: TComponent; Entries: TStringList);
    destructor Destroy; override;
    function SelectedIndex: Integer;
  end;

constructor TJobPicker.CreatePicker(AOwner: TComponent; Entries: TStringList);
var
  pnl: TPanel;
  b: TButton;
begin
  inherited CreateNew(AOwner);
  Caption:=rsHistoryTitle;
  Width:=600;
  Height:=440;
  Position:=poMainFormCenter;
  BorderIcons:=[biSystemMenu];
  FAll:=TStringList.Create;
  FAll.Assign(Entries);

  FEdit:=TEdit.Create(Self);
  FEdit.Parent:=Self;
  FEdit.Align:=alTop;
  FEdit.BorderSpacing.Around:=6;
  FEdit.TextHint:=rsHistorySearchHint;
  FEdit.OnChange:=@FilterChange;
  FEdit.OnKeyDown:=@EditKeyDown;

  pnl:=TPanel.Create(Self);
  pnl.Parent:=Self;
  pnl.Align:=alBottom;
  pnl.Height:=40;
  pnl.BevelOuter:=bvNone;
  b:=TButton.Create(Self);          // zuerst erzeugt = ganz rechts
  b.Parent:=pnl;
  b.Align:=alRight;
  b.Width:=90;
  b.BorderSpacing.Around:=6;
  b.Caption:=rsMbCancel;
  b.Cancel:=True;
  b.ModalResult:=mrCancel;
  b:=TButton.Create(Self);
  b.Parent:=pnl;
  b.Align:=alRight;
  b.Width:=90;
  b.BorderSpacing.Around:=6;
  b.Caption:=rsMbOK;
  b.Default:=True;
  b.ModalResult:=mrOK;

  FList:=TListBox.Create(Self);
  FList.Parent:=Self;
  FList.Align:=alClient;
  FList.BorderSpacing.Left:=6;
  FList.BorderSpacing.Right:=6;
  FList.OnDblClick:=@ListDblClick;

  FilterChange(nil);
  ActiveControl:=FEdit;
end;

destructor TJobPicker.Destroy;
begin
  FAll.Free;
  inherited Destroy;
end;

// Filtert beim Tippen: Datum, Uhrzeit oder Inhalt (Gross-/Kleinschreibung egal)
procedure TJobPicker.FilterChange(Sender: TObject);
var
  i: Integer;
  f: string;
begin
  f:=UTF8LowerCase(Trim(FEdit.Text));
  FList.Items.BeginUpdate;
  try
    FList.Items.Clear;
    for i:=0 to FAll.Count-1 do
      if (f='') or (Pos(f, UTF8LowerCase(FAll[i]))>0) then
        FList.Items.AddObject(FAll[i], FAll.Objects[i]);
  finally
    FList.Items.EndUpdate;
  end;
  if FList.Items.Count>0 then
    FList.ItemIndex:=0;
end;

// Pfeiltasten im Suchfeld bewegen die Auswahl in der Liste
procedure TJobPicker.EditKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  case Key of
    VK_DOWN: if FList.ItemIndex<FList.Items.Count-1 then FList.ItemIndex:=FList.ItemIndex+1;
    VK_UP:   if FList.ItemIndex>0 then FList.ItemIndex:=FList.ItemIndex-1;
    VK_NEXT: FList.ItemIndex:=Min(FList.Items.Count-1, FList.ItemIndex+10);
    VK_PRIOR:FList.ItemIndex:=Max(0, FList.ItemIndex-10);
  else
    exit;
  end;
  Key:=0;
end;

procedure TJobPicker.ListDblClick(Sender: TObject);
begin
  if FList.ItemIndex>=0 then
    ModalResult:=mrOK;
end;

function TJobPicker.SelectedIndex: Integer;
begin
  if FList.ItemIndex<0 then
    Result:=-1
  else
    Result:=PtrInt(FList.Items.Objects[FList.ItemIndex]);
end;

// Kurzvorschau eines Jobs fuer die Suche: Anzahl Etiketten und die ersten
// Texte aus ^FD...^FS, z. B. "[3]  Mueller GmbH | 4711"
function HistoryPreview(const FileName: string): string;
const
  MAX_READ = 65536;
var
  fs: TFileStream;
  s, part: string;
  p, q, n, labels: Integer;
begin
  Result:='';
  try
    fs:=TFileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
    try
      SetLength(s, Min(fs.Size, MAX_READ));
      if s<>'' then fs.ReadBuffer(s[1], Length(s));
    finally
      fs.Free;
    end;
  except
    exit;
  end;
  n:=0;
  p:=1;
  while n<3 do
  begin
    p:=Pos('^FD',s,p);
    if p=0 then break;
    inc(p,3);
    q:=Pos('^FS',s,p);
    if q=0 then q:=Length(s)+1;
    part:=Trim(Copy(s,p,Min(q-p,40)));
    if part<>'' then begin
      if Result<>'' then Result:=Result+' | ';
      Result:=Result+part;
      inc(n);
    end;
    p:=q;
  end;
  labels:=0;
  p:=1;
  repeat
    p:=Pos('^XA',s,p);
    if p>0 then begin
      inc(labels);
      inc(p,3);
    end;
  until p=0;
  if labels>1 then
    Result:=Format('[%d]  %s',[labels,Result]);
  Result:=StringReplace(StringReplace(Result,#13,' ',[rfReplaceAll]),#10,' ',[rfReplaceAll]);
end;

// "zplViewer/0.10.0.131 (+https://github.com/1linux/zpl-viewer)"
function BuildUserAgent: string;
var
  info: TFileVersionInfo;
  ver: string;
begin
  ver:='';
  info:=TFileVersionInfo.Create(nil);
  try
    try
      info.ReadFileInfo;
      ver:=info.VersionStrings.Values['FileVersion'];
    except
      ver:='';
    end;
  finally
    info.Free;
  end;
  if ver='' then ver:='0';
  Result:=Format('zplViewer/%s (+%s)',[ver,PROJECT_URL]);
end;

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
  FHistory:=TStringList.Create;
  FPendingFiles:=TStringList.Create;
  FErrorBubble:=TErrorBubble.Create(Self);
  FErrorBubble.Parent:=Self;
  Image1.OnResize:=@Image1Resize;
  FHistIndex:=-1;
  FUserAgent:=BuildUserAgent;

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
  LoadHistory;
  PruneHistory;
  UpdateLabelNav;
  ApplyStayOnTop;

  StartServer(settings.bindadr, settings.tcpport);
  UpdateStatusInfo;

  StartIpcListener(@IpcFileReceived, @IpcActivate);
  // Erst nach dem Anzeigen des Fensters laden (Fehlermeldungen, Rendern)
  if ParamCount>0 then
    Application.QueueAsyncCall(@OpenStartupFile, 0);
end;

procedure TForm1.FormDestroy(Sender: TObject);
begin
  StopIpcListener;
  Application.RemoveAsyncCalls(Self);
  StopServer;
  ClearLabels;
  FreeAndNil(FHistory);
  FreeAndNil(FPendingFiles);
end;

// Blaettern per Tastatur - aber nicht, solange im ZPL-Editor getippt wird.
// Ist das Code-Panel eingeklappt, behaelt der Editor oft trotzdem den Fokus;
// dann gehoeren die Tasten der Navigation.
//   links/rechts, Bild auf/ab, Pos1/Ende: Etiketten innerhalb eines Jobs
//   hoch/runter: aeltere/neuere Jobs aus dem Verlauf ("Filmrolle")
procedure TForm1.FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
var hasLabels: Boolean;
begin
  // Esc schliesst die Fehler-Sprechblase
  if (Key=VK_ESCAPE) and (Shift=[]) and FErrorBubble.Visible then begin
    FErrorBubble.Dismiss;
    Key:=0;
    exit;
  end;
  if (ActiveControl is TCustomEdit) and FCodeOpen then exit;
  // Strg+C: Etikettenbild in die Zwischenablage (im Editor bleibt Strg+C Text kopieren)
  if (Shift=[ssCtrl]) and (Key=VK_C) then begin
    MICopyImageClick(nil);
    Key:=0;
    exit;
  end;
  if Shift<>[] then exit;
  hasLabels:=Length(FLabels)>1;
  case Key of
    VK_LEFT, VK_PRIOR: if hasLabels then GotoLabel(FLabelIndex-1) else exit;
    VK_RIGHT, VK_NEXT: if hasLabels then GotoLabel(FLabelIndex+1) else exit;
    VK_HOME:           if hasLabels then GotoLabel(0) else exit;
    VK_END:            if hasLabels then GotoLabel(High(FLabels)) else exit;
    VK_UP:             if FHistory.Count>0 then BJobPrevClick(nil) else exit;
    VK_DOWN:           if FHistIndex>=0 then BJobNextClick(nil) else exit;
  else
    exit;
  end;
  Key:=0;
end;

// Aelterer Job. Ist noch keiner aus dem Verlauf angezeigt (z. B. direkt nach
// dem Start), geht es mit dem neuesten los.
procedure TForm1.BJobPrevClick(Sender: TObject);
begin
  if FHistIndex<0 then
    GotoJob(FHistory.Count-1)
  else
    GotoJob(FHistIndex-1);
end;

procedure TForm1.BJobNextClick(Sender: TObject);
begin
  if FHistIndex>=0 then GotoJob(FHistIndex+1);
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
  PruneHistory;            // evtl. kuerzere Aufbewahrungsdauer
  UpdateLabelNav;
  // Nur neu anzeigen - Speichern/Drucken passiert beim Empfang eines Jobs
  if zpldata<>'' then GetLabelaryData(False, True);
end;

procedure TForm1.MenuItem3Click(Sender: TObject);
begin
  Close;
end;

// Verlauf durchsuchen (Strg+F oder Klick auf die Datumsanzeige): direkt zu
// einem Job springen statt hundertfach Pfeil hoch zu druecken
procedure TForm1.MIHistoryClick(Sender: TObject);
var
  entries: TStringList;
  i, idx: Integer;
  dlg: TJobPicker;
begin
  if FBusy or (FHistory.Count=0) then exit;
  entries:=TStringList.Create;
  try
    Screen.Cursor:=crHourGlass;
    try
      for i:=FHistory.Count-1 downto 0 do      // neueste oben
        entries.AddObject(DateTimeToStr(HistoryTime(FHistory[i]))+'    '+
                          HistoryPreview(FHistory[i]), TObject(PtrInt(i)));
    finally
      Screen.Cursor:=crDefault;
    end;
    dlg:=TJobPicker.CreatePicker(Self, entries);
    try
      if dlg.ShowModal=mrOK then begin
        idx:=dlg.SelectedIndex;
        if idx>=0 then GotoJob(idx);
      end;
    finally
      dlg.Free;
    end;
  finally
    entries.Free;
  end;
end;

procedure TForm1.MIClearHistoryClick(Sender: TObject);
var i: Integer;
begin
  if FHistory.Count=0 then exit;
  if MessageDlg(Format(rsHistoryClearConfirm,[FHistory.Count]),
                mtConfirmation, [mbYes, mbNo], 0)<>mrYes then exit;
  for i:=0 to FHistory.Count-1 do
    DeleteFile(FHistory[i]);
  FHistory.Clear;
  FHistIndex:=-1;
  UpdateLabelNav;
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

procedure TForm1.Image1Resize(Sender: TObject);
begin
  if FErrorBubble<>nil then FErrorBubble.Reposition(Image1.BoundsRect);
end;

// Labelary-/Renderfehler nicht modal anzeigen
procedure TForm1.ShowError(const Msg: string);
begin
  FErrorBubble.ShowError(Msg, Image1.BoundsRect);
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

// Stecknadel: Fenster zwischen normal und "immer im Vordergrund" umschalten.
// Die Einstellung wird sofort in der INI gemerkt.
procedure TForm1.SBPinClick(Sender: TObject);
var INI: TINIFile;
begin
  FStayOnTop:=SBPin.Down;
  ApplyStayOnTop;
  try
    INI:=TINIFile.Create(inifile);
    try
      INI.WriteBool('WINDOW','stayontop',FStayOnTop);
    finally
      INI.Free;
    end;
  except
    on E: Exception do
      DebugLn('stayontop konnte nicht gespeichert werden: '+E.Message);
  end;
end;

// Symbol aus "Segoe MDL2 Assets" (ab Windows 10): E718 = Pin, E840 = Pinned.
// Fehlt die Schrift, ersatzweise das Emoji U+1F4CC aus "Segoe UI Symbol".
procedure TForm1.ApplyStayOnTop;
begin
  SBPin.Down:=FStayOnTop;
  if Screen.Fonts.IndexOf('Segoe MDL2 Assets')>=0 then begin
    SBPin.Font.Name:='Segoe MDL2 Assets';
    SBPin.Font.Size:=11;
    if FStayOnTop then SBPin.Caption:=UnicodeToUTF8($E840)
                  else SBPin.Caption:=UnicodeToUTF8($E718);
  end else begin
    SBPin.Font.Name:='Segoe UI Symbol';
    SBPin.Font.Size:=10;
    SBPin.Caption:=UnicodeToUTF8($1F4CC);
  end;
  if FStayOnTop then begin
    SBPin.Hint:=rsPinOn;
    // fsStayOnTop gilt in der LCL nur gegenueber eigenen Fenstern und wird beim
    // Deaktivieren der Anwendung entfernt - systemweit braucht fsSystemStayOnTop.
    FormStyle:=fsSystemStayOnTop;
  end else begin
    SBPin.Hint:=rsPinOff;
    FormStyle:=fsNormal;
  end;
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
  AddToHistory(zpldata);       // neuer Job = neuester Eintrag der Filmrolle
  GetLabelaryData(True);
  FlashTaskbar;                // Hinweis, falls das Fenster im Hintergrund ist
end;

{ ---- Verlauf ("Filmrolle") ------------------------------------------------- }

// Gespeichert wird nur der ZPL-Text (wenige KB je Job), neben der INI-Datei:
// %APPDATA%\zplview_history\ bzw. im portablen Modus neben der EXE.
function TForm1.HistoryDir: string;
begin
  Result:=ExtractFilePath(ExpandFileName(inifile))+
          ChangeFileExt(ExtractFileName(Application.ExeName),'')+'_history'+PathDelim;
end;

// Zeitpunkt des Jobs aus dem Dateinamen (yyyymmdd_hhnnss_zzz.zpl)
function TForm1.HistoryTime(const FileName: string): TDateTime;
var n: string;
begin
  n:=ExtractFileName(FileName);
  if not ((Length(n)>=19) and TryEncodeDateTime(
       StrToIntDef(Copy(n,1,4),0), StrToIntDef(Copy(n,5,2),0), StrToIntDef(Copy(n,7,2),0),
       StrToIntDef(Copy(n,10,2),99), StrToIntDef(Copy(n,12,2),99), StrToIntDef(Copy(n,14,2),99),
       StrToIntDef(Copy(n,17,3),0), Result)) then
    Result:=FileDateToDateTime(FileAge(FileName));
end;

procedure TForm1.LoadHistory;
var
  sr: TSearchRec;
  dir: string;
begin
  FHistory.Clear;
  FHistIndex:=-1;
  dir:=HistoryDir;
  if FindFirst(dir+'*'+HISTORY_EXT, faAnyFile, sr)=0 then
  try
    repeat
      if (sr.Attr and faDirectory)=0 then
        FHistory.Add(dir+sr.Name);
    until FindNext(sr)<>0;
  finally
    FindClose(sr);
  end;
  FHistory.Sort;    // Dateinamen beginnen mit dem Zeitstempel -> alt nach neu
end;

procedure TForm1.AddToHistory(const data: string);
var
  dir, base, fn: string;
  n: Integer;
  fs: TFileStream;
begin
  if (not settings.history) or (data='') then exit;
  dir:=HistoryDir;
  base:=dir+FormatDateTime('yyyymmdd"_"hhnnss"_"zzz', Now);
  fn:=base+HISTORY_EXT;
  n:=1;
  while FileExists(fn) do begin
    fn:=Format('%s-%d%s',[base,n,HISTORY_EXT]);
    inc(n);
  end;
  try
    ForceDirectories(dir);
    fs:=TFileStream.Create(fn, fmCreate);
    try
      fs.WriteBuffer(data[1], Length(data));
    finally
      fs.Free;
    end;
  except
    // Ein nicht schreibbarer Verlauf soll nicht bei jedem Job stoeren
    on E: Exception do begin
      DebugLn('Verlauf nicht gespeichert: '+E.Message);
      exit;
    end;
  end;
  FHistory.Add(fn);
  FHistIndex:=FHistory.Count-1;
  PruneHistory;
end;

// Aelter als die Aufbewahrungsdauer oder mehr als HISTORY_MAX Jobs: weg damit
procedure TForm1.PruneHistory;
var
  limit: TDateTime;
  i: Integer;
begin
  limit:=Now-settings.historydays;
  i:=0;
  while i<FHistory.Count do
    if (FHistory.Count>HISTORY_MAX) or (HistoryTime(FHistory[i])<limit) then
    begin
      DeleteFile(FHistory[i]);
      FHistory.Delete(i);
      if FHistIndex>=i then Dec(FHistIndex);
    end
    else
      inc(i);
  if FHistIndex<-1 then FHistIndex:=-1;
end;

// Job aus dem Verlauf anzeigen - nur ansehen, kein Speichern/Drucken
procedure TForm1.GotoJob(Index: Integer);
var
  s: string;
  fs: TFileStream;
begin
  if FBusy or (Index<0) or (Index>=FHistory.Count) or (Index=FHistIndex) then exit;
  try
    fs:=TFileStream.Create(FHistory[Index], fmOpenRead or fmShareDenyWrite);
    try
      SetLength(s, fs.Size);
      if s<>'' then fs.ReadBuffer(s[1], Length(s));
    finally
      fs.Free;
    end;
  except
    on E: Exception do begin
      ShowMessage(Format(rsHistoryLoadFailed,[FHistory[Index],E.Message]));
      exit;
    end;
  end;
  FHistIndex:=Index;
  zpldata:=s;
  if not TBLock.Checked then begin
    MSourceCode.Text:=zpldata;
    TBLock.Checked:=false;
  end;
  GetLabelaryData(False);
  UpdateLabelNav;          // auch wenn Labelary einen Fehler meldet
end;

{ ---- Dateien, Zwischenablage, Hinweise ------------------------------------- }

// Erkennbarer ZPL-Code: ein ^XA mit nachfolgendem ^XZ. Die Dateiendung ist egal.
function LooksLikeZpl(const s: string): Boolean;
var p: Integer;
begin
  p:=Pos('^XA',s);
  if p=0 then p:=Pos('^xa',s);
  Result:=(p>0) and ((Pos('^XZ',s,p)>0) or (Pos('^xz',s,p)>0));
end;

// Erste Angabe "<cmd><zahl>" im ZPL-Code, z. B. ^PW812 -> 812
function FindZplNumber(const zpl, cmd: string; out Value: Integer): Boolean;
var p, q: Integer;
begin
  Result:=False;
  Value:=0;
  p:=Pos(cmd,zpl);
  if p=0 then p:=Pos(LowerCase(cmd),zpl);
  if p=0 then exit;
  q:=p+Length(cmd);
  while (q<=Length(zpl)) and (zpl[q]=' ') do inc(q);
  p:=q;
  while (q<=Length(zpl)) and (zpl[q] in ['0'..'9']) do inc(q);
  Result:=TryStrToInt(Copy(zpl,p,q-p),Value) and (Value>0);
end;

function TForm1.LabelaryBaseUrl: string;
begin
  if settings.engine=ENGINE_ONPREMISE then
    Result:=Trim(settings.engineurl)
  else
    Result:=LABELARY_PUBLIC_URL;
  if (Result<>'') and (Result[Length(Result)]<>'/') then
    Result:=Result+'/';
end;

// Etikettengroesse in Zoll: aus ^PW (Breite) / ^LL (Laenge) des Jobs, falls
// vorhanden und eingeschaltet, sonst aus den Einstellungen.
procedure TForm1.LabelSizeInches(out W, H: Double);
var d: Integer;
    v: Double;
begin
  W:=settings.width;
  H:=settings.height;
  if not settings.autosize then exit;
  if FindZplNumber(zpldata,'^PW',d) then begin
    v:=Round(d/settings.resolution*100)/100;
    if v>=0.1 then W:=Min(MAX_LABEL_INCH, v);
  end;
  if FindZplNumber(zpldata,'^LL',d) then begin
    v:=Round(d/settings.resolution*100)/100;
    if v>=0.1 then H:=Min(MAX_LABEL_INCH, v);
  end;
end;

// Datei oeffnen (Menue, Drag & Drop, Aufruf): wird angezeigt und in den Verlauf
// aufgenommen, aber nicht als PNG gespeichert oder gedruckt.
// AForce: auch bei verriegeltem Code-Panel den Editor ersetzen (Datei-Aufruf
// ist eine ausdrueckliche Benutzeraktion).
procedure TForm1.OpenZplFile(const FileName: string; AForce: Boolean);
var
  fs: TFileStream;
  s: string;
begin
  if FBusy then exit;
  try
    fs:=TFileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
    try
      if fs.Size>MAX_ZPL_SIZE then begin
        ShowMessage(Format(rsFileTooLarge,[ExtractFileName(FileName),MAX_ZPL_SIZE div (1024*1024)]));
        exit;
      end;
      SetLength(s, fs.Size);
      if s<>'' then fs.ReadBuffer(s[1], Length(s));
    finally
      fs.Free;
    end;
  except
    on E: Exception do begin
      ShowMessage(Format(rsOpenFailed,[FileName,E.Message]));
      exit;
    end;
  end;
  if not LooksLikeZpl(s) then begin
    ShowMessage(Format(rsNotZpl,[ExtractFileName(FileName)]));
    exit;
  end;
  zpldata:=s;
  AddToHistory(zpldata);     // auch geoeffnete Dateien kommen in die Filmrolle
  if AForce or not TBLock.Checked then begin
    MSourceCode.Text:=zpldata;
    TBLock.Checked:=false;
  end;
  GetLabelaryData(False);
  UpdateLabelNav;
end;

// Beim Start uebergebene Datei, z. B. "Oeffnen mit" oder ein Browser-Download
procedure TForm1.OpenStartupFile(Data: PtrInt);
begin
  FPendingFiles.Add(ParamStrUTF8(1));
  ProcessPendingFiles(0);
end;

// Eine weitere Instanz wurde gestartet und hat sich bei dieser gemeldet.
// Laeuft synchron, solange der Absender noch wartet - nur dann darf das
// Fenster sicher in den Vordergrund (sonst blinkt nur die Taskleiste).
procedure TForm1.IpcActivate;
begin
  if WindowState=wsMinimized then begin
    Application.Restore;
    WindowState:=wsNormal;
  end;
  Application.BringToFront;
  ForceForeground(Handle);
end;

// Datei aus einer weiteren Instanz ('' = nur Fenster nach vorn holen)
procedure TForm1.IpcFileReceived(const FileName: string);
begin
  if FileName='' then exit;
  FPendingFiles.Add(FileName);
  ProcessPendingFiles(0);
end;

// Uebergebene Dateien der Reihe nach laden. Wird gerade gerendert, kommt der
// naechste Versuch, sobald FBusy wieder frei ist (siehe GetLabelaryData).
procedure TForm1.ProcessPendingFiles(Data: PtrInt);
var fn: string;
begin
  if FBusy or (FPendingFiles=nil) or (FPendingFiles.Count=0) then exit;
  fn:=FPendingFiles[0];
  FPendingFiles.Delete(0);
  OpenZplFile(fn, True);
  if (FPendingFiles.Count>0) and not FBusy then
    Application.QueueAsyncCall(@ProcessPendingFiles, 0);
end;

procedure TForm1.FormDropFiles(Sender: TObject; const FileNames: array of String);
begin
  if Length(FileNames)>0 then
    OpenZplFile(FileNames[0]);
end;

procedure TForm1.MIOpenClick(Sender: TObject);
var dlg: TOpenDialog;
begin
  dlg:=TOpenDialog.Create(Self);
  try
    dlg.Filter:=rsFilterOpen;
    dlg.FilterIndex:=1;      // "Alle Dateien" - die Endung ist egal, der Inhalt zaehlt
    dlg.Options:=dlg.Options+[ofFileMustExist];
    if dlg.Execute then
      OpenZplFile(dlg.FileName);
  finally
    dlg.Free;
  end;
end;

procedure TForm1.MISaveAsClick(Sender: TObject);
var
  dlg: TSaveDialog;
  fs: TFileStream;
begin
  if zpldata='' then exit;
  dlg:=TSaveDialog.Create(Self);
  try
    dlg.Filter:=rsFilterSave;
    dlg.DefaultExt:='zpl';
    dlg.Options:=dlg.Options+[ofOverwritePrompt];
    if not dlg.Execute then exit;
    try
      fs:=TFileStream.Create(dlg.FileName, fmCreate);
      try
        fs.WriteBuffer(zpldata[1], Length(zpldata));
      finally
        fs.Free;
      end;
    except
      on E: Exception do
        ShowMessage(Format(rsSaveZplFailed,[dlg.FileName,E.Message]));
    end;
  finally
    dlg.Free;
  end;
end;

// Als Bitmap kopieren - das verstehen alle Windows-Programme (Mail, Office, ...)
procedure TForm1.MICopyImageClick(Sender: TObject);
var bmp: TBitmap;
begin
  if Image1.Picture.Graphic=nil then exit;
  bmp:=TBitmap.Create;
  try
    bmp.Assign(Image1.Picture.Graphic);
    Clipboard.Assign(bmp);
  finally
    bmp.Free;
  end;
end;

// Mausposition in Druckpunkten des Etiketts (praktisch zum Pruefen von ^FO)
procedure TForm1.Image1MouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
var R: TRect;
begin
  if rulerDragKind<>rkNone then exit;   // waehrend des Lineal-Ziehens zeigt das Lineal an
  if ImageRect(R) and PtInRect(R, Point(X,Y)) then
    StatusBar1.Panels[2].Text:=Format(rsMousePos,
      [ScreenToPicture(rkVertical,X,R), ScreenToPicture(rkHorizontal,Y,R)])
  else
    StatusBar1.Panels[2].Text:='';
end;

procedure TForm1.Image1MouseLeave(Sender: TObject);
begin
  if rulerDragKind=rkNone then
    StatusBar1.Panels[2].Text:='';
end;

// Taskleistenschaltflaeche blinken lassen, wenn ein Job eintrifft, waehrend
// das Fenster im Hintergrund ist. Hoert auf, sobald es aktiviert wird.
procedure TForm1.FlashTaskbar;
{$IFDEF WINDOWS}
  procedure DoFlash(h: THandle);
  var fi: TFlashWInfoRec;
  begin
    if h=0 then exit;
    FillChar(fi, SizeOf(fi), 0);
    fi.cbSize:=SizeOf(fi);
    fi.hwnd:=h;
    fi.dwFlags:=FLASHW_ALL or FLASHW_TIMERNOFG;
    FlashWindowEx(fi);
  end;
{$ENDIF}
begin
{$IFDEF WINDOWS}
  if Application.Active then exit;
  DoFlash(Handle);
  {$PUSH}{$WARN SYMBOL_PLATFORM OFF}
  DoFlash(WidgetSet.AppHandle);   // Taskleistenknopf gehoert ggf. dem Anwendungsfenster
  {$POP}
{$ENDIF}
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
  URL, base, dpi, retry, dumpfile: string;
  FmtSet: TFormatSettings;
  attempt, wait: Integer;
  w, h: Double;
begin
  Result:=False;
  ErrorMsg:='';
  LabelCount:=1;
  URL:='';

  base:=LabelaryBaseUrl;
  // OpenSSL wird nur fuer https gebraucht (ein eigener Server kann auch http sein)
  if (Pos('https://',LowerCase(base))=1) and not InitSSLInterface then begin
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
  LabelSizeInches(w, h);
  URL:=Format('%sprinters/%s/labels/%sx%s/%d/',
              [base, dpi, FloatToStr(w,FmtSet), FloatToStr(h,FmtSet), Index]);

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
    // Ehrlicher User-Agent statt des fpweb-Standards: zeigt Labelary, welches
    // Programm anfragt (Name, Version, Projektseite) - keine persoenlichen Daten.
    Client.AddHeader('User-Agent',FUserAgent);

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
      ShowError(errormsg);
      exit;
    end;
  end;
  FLabelIndex:=Index;
  UpdateLabelNav;
  Result:=True;
end;

// Leiste ueber der Statusbar: links Etiketten des Jobs, rechts die Filmrolle.
// Sichtbar ist nur, was es auch zu blaettern gibt.
procedure TForm1.UpdateLabelNav;
var
  n, h: Integer;
  showLabels, showJobs: Boolean;
begin
  n:=Length(FLabels);
  h:=0;
  if FHistory<>nil then h:=FHistory.Count;
  showLabels:=n>1;
  showJobs:=(h>1) or ((h=1) and (FHistIndex<0));

  BLabelPrev.Visible:=showLabels;
  LLabelPos.Visible:=showLabels;
  BLabelNext.Visible:=showLabels;
  LLabelPos.Caption:=Format(rsLabelPos,[FLabelIndex+1,n]);
  BLabelPrev.Enabled:=FLabelIndex>0;
  BLabelNext.Enabled:=FLabelIndex<n-1;

  BJobPrev.Visible:=showJobs;
  LJobPos.Visible:=showJobs;
  BJobNext.Visible:=showJobs;
  if (FHistIndex>=0) and (FHistIndex<h) then
    LJobPos.Caption:=Format(rsJobPos,[DateTimeToStr(HistoryTime(FHistory[FHistIndex])),FHistIndex+1,h])
  else
    LJobPos.Caption:=Format(rsHistoryCount,[h]);
  BJobPrev.Enabled:=(h>0) and (FHistIndex<>0);
  BJobNext.Enabled:=(FHistIndex>=0) and (FHistIndex<h-1);
  MIClearHistory.Enabled:=h>0;
  MIHistory.Enabled:=h>0;
  MISaveAs.Enabled:=zpldata<>'';
  MICopyImage.Enabled:=Image1.Picture.Graphic<>nil;

  PanelNav.Visible:=showLabels or showJobs;
end;

// Blaettern: zeigt nur an - kein erneutes Speichern/Drucken, kein Jobzaehler
procedure TForm1.GotoLabel(Index: Integer);
var errormsg: string;
    ok: Boolean;
begin
  if FBusy or (Index<0) or (Index>High(FLabels)) or (Index=FLabelIndex) then exit;
  FErrorBubble.Dismiss;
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
      ShowError(Format(rsLabelFailed,[Index+1,Length(FLabels),errormsg]));
  finally
    FBusy:=False;
    if (FPendingFiles<>nil) and (FPendingFiles.Count>0) then
      Application.QueueAsyncCall(@ProcessPendingFiles, 0);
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
  FErrorBubble.Dismiss;      // alter Fehler gilt nicht mehr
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
      ShowError(errormsg);
      exit;
    end;
    if not DisplayLabel(idx) then exit;
    // Nur neue Jobs zaehlen - Rotation, Einstellungen oder Verlauf nicht
    if not AOutput then exit;
    inc(jobCnt);
    StatusBar1.Panels[0].Text:=Format('#%d - %s',[jobCnt,DateTimeToStr(Now)]);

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
            ShowError(Format(rsLabelFailed,[i+1,Length(FLabels),errormsg])+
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
    if (FPendingFiles<>nil) and (FPendingFiles.Count>0) then
      Application.QueueAsyncCall(@ProcessPendingFiles, 0);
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
        history:=INI.ReadBool('SETTINGS','history',history);
        historydays:=INI.ReadInteger('SETTINGS','historydays',historydays);
        autosize:=INI.ReadBool('SETTINGS','autosize',autosize);
        engine:=INI.ReadInteger('SETTINGS','engine',engine);
        engineurl:=INI.ReadString('SETTINGS','engineurl',engineurl);
      end;
      FStayOnTop:=INI.ReadBool('WINDOW','stayontop',FStayOnTop);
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
    if not IsValidHistoryDays(historydays) then historydays:=7;
    // Eigener Server nur mit gueltiger URL, sonst oeffentlicher Dienst
    if (engine<>ENGINE_ONPREMISE) or not IsValidEngineUrl(engineurl) then
      engine:=ENGINE_LABELARY;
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
        INI.WriteBool('SETTINGS','history',history);
        INI.WriteInteger('SETTINGS','historydays',historydays);
        INI.WriteBool('SETTINGS','autosize',autosize);
        INI.WriteInteger('SETTINGS','engine',engine);
        INI.WriteString('SETTINGS','engineurl',engineurl);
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
    history:=true;
    historydays:=7;
    autosize:=true;
    engine:=ENGINE_LABELARY;
    engineurl:='';
  end;
end;

end.
