unit zplview_settings;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs, Buttons, StdCtrls,
  Printers, ExtCtrls;

const
  MAX_LABEL_INCH = 15.0;   // Labelary-Grenze fuer Breite und Hoehe

resourcestring
  rsInvalidSize    = 'Breite und Höhe müssen Zahlen größer 0 und höchstens %s Zoll sein.';
  rsInvalidPort    = 'Der TCP-Port muss eine Zahl zwischen 1 und 65535 sein.';
  rsInvalidBindAdr = 'Die Bind-Adresse muss eine IPv4-Adresse sein (z. B. 0.0.0.0 für alle Netzwerkkarten).';
  rsInvalidChoice  = 'Bitte Auflösung und Rotation auswählen.';
  rsInvalidHistoryDays = 'Die Aufbewahrungsdauer muss zwischen 1 und 3650 Tagen liegen.';
  rsInvalidEngineUrl = 'Für den eigenen Labelary-Server bitte eine URL eingeben, die mit http:// oder https:// beginnt (z. B. http://server:8080/v1/).';

const
  ENGINE_LABELARY  = 0;   // oeffentlicher Dienst api.labelary.com
  ENGINE_ONPREMISE = 1;   // eigener Labelary-Server (URL in den Einstellungen)

type
  ZViewSettings = record
    resolution : integer;
    rotation : integer;
    width,height: real;
    save : boolean;
    savepath:string;
    print:boolean;
    printraw:boolean;
    printer:string;
    executescript:boolean;
    scriptpath:string;
    tcpport:integer;
    bindadr:string;
    saverawdata:boolean;
    history:boolean;        // empfangene Jobs fuer die "Filmrolle" speichern
    historydays:integer;    // Aufbewahrungsdauer in Tagen
    autosize:boolean;       // Etikettengroesse aus ^PW/^LL des Jobs uebernehmen
    engine:integer;         // ENGINE_LABELARY / ENGINE_ONPREMISE
    engineurl:string;       // Basis-URL des eigenen Labelary-Servers
  end;

  { TFormSettings }

  TFormSettings = class(TForm)
    BitBtn1: TBitBtn;
    BitBtn2: TBitBtn;
    Button1: TButton;
    ChbAutoSize: TCheckBox;
    ChbHistory: TCheckBox;
    ChbSave: TCheckBox;
    ChbPrint: TCheckBox;
    ChbRaw: TCheckBox;
    ChbScript: TCheckBox;
    ChbSaveRaw: TCheckBox;
    ComPrinter: TComboBox;
    ComRes: TComboBox;
    ComRotate: TComboBox;
    Edit1: TEdit;
    EdtScript: TEdit;
    EdtPort: TEdit;
    EdtPath: TEdit;
    EdtHeight: TEdit;
    EdtBind: TEdit;
    EdtHistDays: TEdit;
    EdtWidth: TEdit;
    Label1: TLabel;
    Label2: TLabel;
    Label3: TLabel;
    Label4: TLabel;
    Label5: TLabel;
    Label6: TLabel;
    Label7: TLabel;
    Label8: TLabel;
    RGEngine: TRadioGroup;
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure RGEngineClick(Sender: TObject);
  private
    function ValidateInput: Boolean;
  public
    procedure PutSettings(const setup:ZViewSettings);
    procedure GetSettings(VAR setup:ZViewSettings);
  end;

function IsValidResolution(v: Integer): Boolean;
function IsValidRotation(v: Integer): Boolean;
function IsValidLabelSize(v: Double): Boolean;
function IsValidPort(v: Integer): Boolean;
function IsValidIPv4(const s: string): Boolean;
function IsValidHistoryDays(v: Integer): Boolean;
function IsValidEngineUrl(const s: string): Boolean;
function TryParseFloat(const s: string; out v: Double): Boolean;

var
  FormSettings: TFormSettings;

implementation

{$R *.lfm}

function IsValidResolution(v: Integer): Boolean;
begin
  Result:=(v=152) or (v=203) or (v=300) or (v=600);
end;

function IsValidRotation(v: Integer): Boolean;
begin
  Result:=(v=0) or (v=90) or (v=180) or (v=270);
end;

function IsValidLabelSize(v: Double): Boolean;
begin
  Result:=(v>0) and (v<=MAX_LABEL_INCH);
end;

function IsValidPort(v: Integer): Boolean;
begin
  Result:=(v>=1) and (v<=65535);
end;

function IsValidIPv4(const s: string): Boolean;
var
  parts: TStringArray;
  i, n: Integer;
begin
  parts:=s.Split('.');
  Result:=Length(parts)=4;
  if not Result then exit;
  for i:=0 to 3 do
    if (parts[i]='') or (Length(parts[i])>3) or
       not TryStrToInt(parts[i], n) or (n<0) or (n>255) then
      exit(False);
end;

function IsValidHistoryDays(v: Integer): Boolean;
begin
  Result:=(v>=1) and (v<=3650);
end;

function IsValidEngineUrl(const s: string): Boolean;
var l: string;
begin
  l:=LowerCase(Trim(s));
  Result:=((Pos('http://',l)=1) and (Length(l)>7)) or
          ((Pos('https://',l)=1) and (Length(l)>8));
end;

// Akzeptiert sowohl Komma als auch Punkt als Dezimaltrenner
function TryParseFloat(const s: string; out v: Double): Boolean;
var fs: TFormatSettings;
begin
  fs:=DefaultFormatSettings;
  fs.DecimalSeparator:='.';
  fs.ThousandSeparator:=#0;
  Result:=TryStrToFloat(StringReplace(Trim(s),',','.',[rfReplaceAll]), v, fs);
end;

// Combobox-Eintrag auswaehlen, bei unbekanntem Wert den Standard nehmen
procedure SelectItem(Combo: TComboBox; const Value, Default: string);
begin
  Combo.ItemIndex:=Combo.Items.IndexOf(Value);
  if Combo.ItemIndex<0 then
    Combo.ItemIndex:=Combo.Items.IndexOf(Default);
end;

{ TFormSettings }

procedure TFormSettings.PutSettings(const setup:ZViewSettings);
begin
  ComPrinter.Items.Assign(Printer.Printers);
  with setup do begin
    SelectItem(ComRes, IntToStr(resolution), '203');
    SelectItem(ComRotate, IntToStr(rotation), '0');
    EdtWidth.Text:=FloatToStr(width);
    EdtHeight.Text:=FloatToStr(height);
    ChbSave.Checked:= save;
    EdtPath.Text:=savepath;
    ChbPrint.Checked:=print;
    ChbRaw.Checked:=printraw;
    ComPrinter.ItemIndex:=ComPrinter.Items.IndexOf(printer);
    ChbScript.Checked:=executescript;
    ChbSaveRaw.Checked:=saverawdata;
    EdtScript.Text:=scriptpath;
    EdtPort.Text:=IntToStr(tcpport);
    EdtBind.Text:=bindadr;
    ChbHistory.Checked:=history;
    EdtHistDays.Text:=IntToStr(historydays);
    ChbAutoSize.Checked:=autosize;
    if engine=ENGINE_ONPREMISE then
      RGEngine.ItemIndex:=ENGINE_ONPREMISE
    else
      RGEngine.ItemIndex:=ENGINE_LABELARY;
    Edit1.Text:=engineurl;
  end;
  RGEngineClick(nil);
end;

// Das URL-Feld ist nur fuer den eigenen Server relevant
procedure TFormSettings.RGEngineClick(Sender: TObject);
begin
  Edit1.Enabled:=RGEngine.ItemIndex=ENGINE_ONPREMISE;
end;

function TFormSettings.ValidateInput: Boolean;
var
  w, h: Double;
  port, days: Integer;
begin
  Result:=False;
  if (ComRes.ItemIndex<0) or (ComRotate.ItemIndex<0) then begin
    ShowMessage(rsInvalidChoice);
    exit;
  end;
  if not (TryParseFloat(EdtWidth.Text, w) and IsValidLabelSize(w) and
          TryParseFloat(EdtHeight.Text, h) and IsValidLabelSize(h)) then begin
    ShowMessage(Format(rsInvalidSize,[FloatToStr(MAX_LABEL_INCH)]));
    EdtWidth.SetFocus;
    exit;
  end;
  if not (TryStrToInt(Trim(EdtPort.Text), port) and IsValidPort(port)) then begin
    ShowMessage(rsInvalidPort);
    EdtPort.SetFocus;
    exit;
  end;
  if not IsValidIPv4(Trim(EdtBind.Text)) then begin
    ShowMessage(rsInvalidBindAdr);
    EdtBind.SetFocus;
    exit;
  end;
  if not (TryStrToInt(Trim(EdtHistDays.Text), days) and IsValidHistoryDays(days)) then begin
    ShowMessage(rsInvalidHistoryDays);
    EdtHistDays.SetFocus;
    exit;
  end;
  if (RGEngine.ItemIndex=ENGINE_ONPREMISE) and not IsValidEngineUrl(Edit1.Text) then begin
    ShowMessage(rsInvalidEngineUrl);
    Edit1.SetFocus;
    exit;
  end;
  Result:=True;
end;

procedure TFormSettings.FormCloseQuery(Sender: TObject; var CanClose: Boolean);
begin
  // Nur bei OK pruefen - Abbrechen muss immer moeglich sein
  if ModalResult=mrOK then
    CanClose:=ValidateInput;
end;

// Darf erst nach erfolgreicher Validierung (OK im Dialog) aufgerufen werden
procedure TFormSettings.GetSettings(VAR setup:ZViewSettings);
var v: Double;
begin
  with setup do begin
    resolution:=StrToIntDef(ComRes.Text, resolution);
    rotation:=StrToIntDef(ComRotate.Text, rotation);
    if TryParseFloat(EdtWidth.Text, v) then width:=v;
    if TryParseFloat(EdtHeight.Text, v) then height:=v;
    save:=ChbSave.Checked;
    savepath:=Trim(EdtPath.Text);
    print:=ChbPrint.Checked;
    printraw:=ChbRaw.Checked;
    printer:=ComPrinter.Text;
    executescript:=ChbScript.Checked;
    saverawdata:=ChbSaveRaw.Checked;
    scriptpath:=EdtScript.Text;
    tcpport:=StrToIntDef(Trim(EdtPort.Text), tcpport);
    bindadr:=Trim(EdtBind.Text);
    history:=ChbHistory.Checked;
    historydays:=StrToIntDef(Trim(EdtHistDays.Text), historydays);
    autosize:=ChbAutoSize.Checked;
    if RGEngine.ItemIndex=ENGINE_ONPREMISE then
      engine:=ENGINE_ONPREMISE
    else
      engine:=ENGINE_LABELARY;
    engineurl:=Trim(Edit1.Text);
  end;
end;

end.
