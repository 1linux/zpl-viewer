unit zplview_main;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs, Menus, ExtCtrls,
  StdCtrls, ComCtrls, Sockets, ssockets,fphttpclient;

type

  { TForm1 }

  TForm1 = class(TForm)
    Image1: TImage;
    MainMenu1: TMainMenu;
    MenuItem1: TMenuItem;
    MenuItem2: TMenuItem;
    MenuItem3: TMenuItem;
    AcceptTimer: TTimer;
    Shape1: TShape;
    StatusBar1: TStatusBar;
    procedure AcceptTimerTimer(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormCreate(Sender: TObject);
    procedure MenuItem3Click(Sender: TObject);
    procedure StatusBar1Click(Sender: TObject);
  private
    socket : TINetServer;
    zpldata : Pointer;
    deg : integer;
    procedure ReadJetData(Sender: TObject; DataStream: TSocketStream);
    procedure NothingHappened(Sender: TObject);
  public

  end;

var
  Form1: TForm1;

implementation

{$R *.lfm}

{ TForm1 }

procedure TForm1.FormCreate(Sender: TObject);
begin
  GetMem (zpldata, 1000000);        // 1MB sollte für ZPL reichen ?!?
  FillChar (zpldata^,1000000,0);

  socket := TINetServer.Create(9100);
  socket.ReuseAddress:=true;
  socket.MaxConnections:=1;
  socket.OnConnect:=@ReadJetData;
  socket.OnIdle:=@NothingHappened;
  socket.Bind;
  socket.Listen;
  //socket.SetNonBlocking;
  socket.AcceptIdleTimeOut:=100;
  deg:=0;
end;


procedure TForm1.MenuItem3Click(Sender: TObject);
begin
  Form1.Close;
end;

procedure TForm1.StatusBar1Click(Sender: TObject);
begin
  deg:=deg+90;
  if deg>270 then deg:=0;
  StatusBar1.Panels[1].Text:=IntToStr(deg);
  Image1.Picture.Clear;
end;

procedure TForm1.AcceptTimerTimer(Sender: TObject);
begin
  socket.StartAccepting;
end;

procedure TForm1.NothingHappened(Sender: TObject);
begin
  socket.StopAccepting;
end;


procedure TForm1.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  socket.Free;
  FreeMem (zpldata,1000000);
end;

procedure TForm1.ReadJetData(Sender: TObject; DataStream: TSocketStream);
var len: LongInt;
    FPHTTPClient: TFPHTTPClient;
    URL: String;
    PostData: TMemoryStream;
    PngData: TMemoryStream;
    offset:LongInt;
begin
  //WriteLn('Accepting client: ', HostAddrToStr(NetToHost(Data.RemoteAddress.sin_addr)));
  offset:=0;
  repeat
    len := DataStream.Read( (zpldata+offset)^ , 1000000-offset);
    if len>0 then offset:=offset+len;
  until len<=0;
  DataStream.Free;

  FPHTTPClient := TFPHTTPClient.Create(nil);
  PostData := TMemoryStream.Create;
  PngData := TMemoryStream.Create;
  try
    FPHTTPClient.AllowRedirect := True;
    PostData.Write(zpldata^,offset);
    PostData.Position := 0;
    FPHTTPClient.RequestBody:=PostData;
    FPHTTPClient.AddHeader('X-Rotation',IntToStr(deg));
    try
      URL:='http://api.labelary.com/v1/printers/8dpmm/labels/6x6/0/';
      FPHTTPClient.Post(URL,PngData);
      PngData.Position := 0;
      Image1.Picture.LoadFromStream(PngData);
      StatusBar1.Panels[0].Text:=DateTimeToStr(Now);
    except
      on E: exception do
        ShowMessage(E.Message);
    end;
  finally
    FreeAndNil(PostData);
    FreeAndNil(PngData);
    FreeAndNil(FPHTTPClient);
  end;
end;


end.

