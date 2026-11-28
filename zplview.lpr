program zplview;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces, // this includes the LCL widgetset
  Forms, LazUTF8, LazFileUtils, zplview_main, zplview_settings, zplview_ipc,
  printer4lazarus;

{$R *.res}

var
  StartFile: string;

begin
  // Einzelinstanz: Laeuft schon eine Instanz, uebernimmt sie die Datei
  // ("Oeffnen mit", Browser-Download) bzw. holt sich nur nach vorn. Diese
  // Instanz endet dann sofort - ohne Empfangsport und ohne Meldung.
  if ParamCount>0 then
    StartFile:=ExpandFileNameUTF8(ParamStrUTF8(1))
  else
    StartFile:='';
  if SendToRunningInstance(StartFile) then
    Exit;

  RequireDerivedFormResource:=True;
  Application.Scaled:=True;
  Application.Initialize;
  Application.CreateForm(TForm1, Form1);
  Application.CreateForm(TFormSettings, FormSettings);
  Application.Run;
end.

