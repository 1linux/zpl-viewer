unit zplview_settings;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs, Buttons, StdCtrls,Printers;

type
  ZViewSettings = record
    resolution : integer;
    rotation : integer;
    width,height: integer;
    save : boolean;
    savepath:string;
    print:boolean;
    printraw:boolean;
    printer:string;
    executescript:boolean;
    scriptpath:string;
    tcpport:integer;
    bindadr:string;
  end;

  { TFormSettings }

  TFormSettings = class(TForm)
    BitBtn1: TBitBtn;
    BitBtn2: TBitBtn;
    Button1: TButton;
    CheckBox1: TCheckBox;
    CheckBox2: TCheckBox;
    CheckBox3: TCheckBox;
    CheckBox4: TCheckBox;
    ComPrinter: TComboBox;
    ComRes: TComboBox;
    ComRotate: TComboBox;
    Edit1: TEdit;
    EdtPort: TEdit;
    EdtPath: TEdit;
    EdtHeight: TEdit;
    EdtBind: TEdit;
    EdtWidth: TEdit;
    Label1: TLabel;
    Label2: TLabel;
    Label3: TLabel;
    Label4: TLabel;
    Label5: TLabel;
    Label6: TLabel;
    procedure FormShow(Sender: TObject);
  private

  public
    procedure PutSettings(VAR setup:ZViewSettings);
    procedure GetSettings(VAR setup:ZViewSettings);
  end;

var
  FormSettings: TFormSettings;

implementation

{$R *.lfm}

{ TFormSettings }

procedure TFormSettings.FormShow(Sender: TObject);
begin
  ComPrinter.Items.Assign(Printer.Printers);
end;
procedure TFormSettings.PutSettings(VAR setup:ZViewSettings);
begin

end;

procedure TFormSettings.GetSettings(VAR setup:ZViewSettings);
begin

end;

end.

