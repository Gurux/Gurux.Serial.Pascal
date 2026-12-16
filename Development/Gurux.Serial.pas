{ --------------------------------------------------------------------------
  Gurux Ltd

  Copyright (c) Gurux Ltd.

  This file is part of Gurux Device Framework.

  Commit: $Format:%H$
  Date:   $Format:%cI$

  This software is available under either of the following licenses:

  1. GNU General Public License, version 2 only (GPL-2.0-only).
     See the LICENSE file included with this distribution.

  2. A commercial license granted by Gurux Ltd under a separate written
     agreement. Use under this option requires a valid commercial license
     and is governed by the terms of that agreement.

  If you have not obtained a commercial license from Gurux Ltd,
  use of this software is governed by GPL-2.0-only.

  Commercial licensing: https://www.gurux.fi/

  SPDX-License-Identifier: GPL-2.0-only OR LicenseRef-Gurux-Commercial
  -------------------------------------------------------------------------- }

/// Synchronous and asynchronous serial media for the Gurux Device Framework.
unit Gurux.Serial;

interface

uses Classes, SysUtils, SyncObjs, Gurux.Common.Async, Gurux.Common.Media,
  Gurux.Common.Settings, Gurux.Common.Types, Gurux.Serial.Driver;

type
  TGXSerial = class;

  /// Keep this reference alive through Close and all pending asynchronous operations.
  IGXSerial = interface(IGXMedia)
    ['{5586737D-C18D-43EE-8497-123F4F39C89A}']
    /// Borrow the typed endpoint for serial-specific operations.
    function Endpoint: TGXSerial;
  end;

  /// Serial transport with a single reader per session and serialized writes.
  /// Change line and lifecycle settings on the owner thread. Callbacks run on the publisher.
  TGXSerial = class(TGXMediaBase, IGXSerial)
  private
    FGuard, FWriter: TCriticalSection;
    FReader: TThread;
    FFactory: TGXSerialDriverFactory;
    FDriver: IGXSerialDriver;
    FPort: string;
    FLine: TGXSerialLine;
    FReceiveDelay, FAsyncWaitTime: Integer;
    FOpening, FClosing: Boolean;
    function Current: IGXSerialDriver;
    function Device: IGXSerialDriver;
    procedure ReaderLoop;
    procedure Stop(Finished: Boolean);
    procedure JoinReader;
    procedure SetPort(const Value: string);
    procedure ApplyLine(const Value: TGXSerialLine; const Name: string);
    class function Probe(Operation: TGXOperation): Boolean;
    procedure SetBaudRate(Value: Integer);
    procedure SetDataBits(Value: Integer);
    procedure SetParity(Value: TParity);
    procedure SetStopBits(Value: TStopBits);
    procedure SetHandshake(Value: THandshake);
    procedure SetDtrEnable(Value: Boolean);
    procedure SetRtsEnable(Value: Boolean);
  protected
    /// Serialize Python-compatible XML or JSON field names.
    procedure WriteSettings(Fields: TGXSettings; Xml: Boolean); override;
    /// Read current or legacy settings atomically while closed.
    procedure ApplySettings(Fields: TGXSettings); override;
  public
    /// Configure an unopened port. Factory is optional and its owner must outlive the media.
    constructor Create(const PortName: string = ''; Rate: Integer = 9600;
      Bits: Integer = 8; ParityMode: TParity = paNone; Stops: TStopBits = sbOne;
      Factory: TGXSerialDriverFactory = nil);
    /// Shut down outstanding I/O and release the reader. Never destroy from a callback.
    destructor Destroy; override;
    /// Return this endpoint without transferring ownership.
    function Endpoint: TGXSerial;
    /// Discover local ports without opening them.
    class function GetPortNames: TGXPortNames; static;
    /// Return common line rates. Device support is checked by the driver.
    class function GetAvailableBaudRates(const PortName: string = ''): TGXBaudRates; static;
    /// Probe an exclusive open using default settings. May change physical signal levels.
    class function IsPortAvailable(const PortName: string): Boolean; static;
    /// Caller owns the worker. Await returns False for unavailable ports.
    class function IsPortAvailableAsync(const PortName: string): TGXOperation;
    /// Collect all invalid port and line settings without opening the device.
    function GetValidationErrors: TGXValidationErrors; override;
    /// Configured port name for event senders and diagnostics.
    function GetName: string; override;
    /// Return the settings wrapper name Serial.
    function GetMediaType: string; override;
    /// Format the port and serial line using Gurux display conventions.
    function ToString: string; override;
    /// Validate, open and start the reader. Reopening clears buffered replies and counters.
    procedure Open; override;
    /// Whether a live driver belongs to the current session.
    function IsOpen: Boolean; override;
    /// Cancel pending I/O and join the reader unless called on the reader itself.
    procedure Close; override;
    /// Write all bytes, retrying partial writes. Receiver is ignored for serial links.
    /// On failure no bytes are credited to the sent counter.
    procedure Send(const Data: TBytes; const Receiver: string = ''); override;
    /// Change the transmit break signal on an open device.
    procedure SetBreakState(Value: Boolean);
    /// Unread bytes in the native input queue.
    function GetBytesToRead: Integer;
    /// Pending bytes in the native output queue.
    function GetBytesToWrite: Integer;
    /// Read the carrier detect input.
    function GetCDHolding: Boolean;
    /// Read the clear-to-send input independently of the handshake policy.
    function GetCtsHolding: Boolean;
    /// Read the data-set-ready input.
    function GetDsrHolding: Boolean;
    /// Device name or path used on the next Open.
    property Port: string read FPort write SetPort;
    /// Alias for Port, matching the JSON field.
    property PortName: string read FPort write SetPort;
    /// Baud rate in bits per second.
    property BaudRate: Integer read FLine.BaudRate write SetBaudRate;
    /// Number of data bits per character.
    property DataBits: Integer read FLine.DataBits write SetDataBits;
    /// Parity check applied to each character.
    property Parity: TParity read FLine.Parity write SetParity;
    /// Stop-bit format, independent of the serialized ordinal.
    property StopBits: TStopBits read FLine.StopBits write SetStopBits;
    /// Software or hardware flow control.
    property Handshake: THandshake read FLine.Handshake write SetHandshake;
    /// Desired data terminal ready output.
    property DtrEnable: Boolean read FLine.DtrEnable write SetDtrEnable;
    /// Manual request-to-send level when hardware handshaking is off.
    property RtsEnable: Boolean read FLine.RtsEnable write SetRtsEnable;
    /// Legacy delay in milliseconds. Stored for compatibility, not a receive deadline.
    property ReceiveDelay: Integer read FReceiveDelay write FReceiveDelay;
    /// Legacy asynchronous wait value. Use TReceiveParameters.WaitTime for deadlines.
    property AsyncWaitTime: Integer read FAsyncWaitTime write FAsyncWaitTime;
    /// Unread bytes in the native input queue.
    property BytesToRead: Integer read GetBytesToRead;
    /// Pending bytes in the native output queue.
    property BytesToWrite: Integer read GetBytesToWrite;
    /// Read the carrier detect input.
    property CDHolding: Boolean read GetCDHolding;
    /// Read the clear-to-send input independently of the handshake policy.
    property CtsHolding: Boolean read GetCtsHolding;
    /// Read the data-set-ready input.
    property DsrHolding: Boolean read GetDsrHolding;
  end;

implementation

uses {$IFDEF MSWINDOWS}Gurux.Serial.Windows{$ELSE}Gurux.Serial.Linux{$ENDIF};

type
  TSerialReader = class(TThread)
  private
    FOwner: TGXSerial;
  protected
    procedure Execute; override;
  public
    constructor Create(Owner: TGXSerial);
  end;

constructor TSerialReader.Create(Owner: TGXSerial);
begin
  inherited Create(True);
  FOwner := Owner;
end;

procedure TSerialReader.Execute;
begin
  if not Terminated then
    FOwner.ReaderLoop;
end;

constructor TGXSerial.Create(const PortName: string; Rate, Bits: Integer;
  ParityMode: TParity; Stops: TStopBits; Factory: TGXSerialDriverFactory);
begin
  inherited Create;
  FGuard := TCriticalSection.Create;
  FWriter := TCriticalSection.Create;
  FFactory := Factory;
  FPort := PortName;
  FLine := TGXSerialLine.Defaults;
  FLine.BaudRate := Rate;
  FLine.DataBits := Bits;
  FLine.Parity := ParityMode;
  FLine.StopBits := Stops;
end;

destructor TGXSerial.Destroy;
begin
  if Assigned(FGuard) then
    Close;
  FWriter.Free;
  FGuard.Free;
  inherited Destroy;
end;

function TGXSerial.Endpoint: TGXSerial;
begin
  Result := Self;
end;

class function TGXSerial.GetPortNames: TGXPortNames;
begin
  Result := NativePortNames;
end;

class function TGXSerial.GetAvailableBaudRates(const PortName: string): TGXBaudRates;
begin
  Result := TGXBaudRates.Create(300, 600, 1200, 1800, 2400, 4800, 9600, 14400,
    19200, 38400, 56000, 57600, 115200, 128000, 230400, 256000, 460800, 921600);
end;

class function TGXSerial.IsPortAvailable(const PortName: string): Boolean;
var
  Driver: IGXSerialDriver;
begin
  Result := False;
  if Trim(PortName) = '' then
    Exit;
  Driver := CreateNativeDriver;
  try
    try
      Driver.Open(PortName, TGXSerialLine.Defaults);
      Result := Driver.IsOpen;
    except
      on EGXSerialError do Result := False;
      on EArgumentException do Result := False;
    end;
  finally
    Driver.Close;
  end;
end;

class function TGXSerial.Probe(Operation: TGXOperation): Boolean;
begin
  Result := not Operation.Cancelled and IsPortAvailable(Operation.Receiver);
end;

class function TGXSerial.IsPortAvailableAsync(const PortName: string): TGXOperation;
begin
  Result := TGXOperation.Create(Probe, nil, 0, nil, PortName);
end;

function TGXSerial.GetName: string;
begin
  FGuard.Acquire;
  try
    Result := FPort;
  finally
    FGuard.Release;
  end;
end;

function TGXSerial.GetMediaType: string;
begin
  Result := 'Serial';
end;

function TGXSerial.ToString: string;
const
  Names: array[TParity] of string = ('NONE', 'ODD', 'EVEN', 'MARK', 'SPACE');
begin
  Result := GetName + ':' + IntToStr(BaudRate) + ' ' + IntToStr(DataBits) +
    Names[Parity] + IntToStr(Ord(StopBits) + 1);
end;

procedure TGXSerial.SetPort(const Value: string);
begin
  FGuard.Acquire;
  try
    if Value = FPort then
      Exit;
    FPort := Value;
  finally
    FGuard.Release;
  end;
  Changed('port');
end;

procedure TGXSerial.ApplyLine(const Value: TGXSerialLine; const Name: string);
var
  Driver: IGXSerialDriver;
begin
  Driver := Current;
  if Driver <> nil then
  begin
    CheckLine(Value);
    Driver.Configure(Value);
  end;
  FLine := Value;
  Changed(Name);
end;

procedure TGXSerial.SetBaudRate(Value: Integer);
var
  Line: TGXSerialLine;
begin
  if Value = FLine.BaudRate then
    Exit;
  Line := FLine;
  Line.BaudRate := Value;
  ApplyLine(Line, 'baudRate');
end;

procedure TGXSerial.SetDataBits(Value: Integer);
var
  Line: TGXSerialLine;
begin
  if Value = FLine.DataBits then
    Exit;
  Line := FLine;
  Line.DataBits := Value;
  ApplyLine(Line, 'dataBits');
end;

procedure TGXSerial.SetParity(Value: TParity);
var
  Line: TGXSerialLine;
begin
  if Value = FLine.Parity then
    Exit;
  Line := FLine;
  Line.Parity := Value;
  ApplyLine(Line, 'parity');
end;

procedure TGXSerial.SetStopBits(Value: TStopBits);
var
  Line: TGXSerialLine;
begin
  if Value = FLine.StopBits then
    Exit;
  Line := FLine;
  Line.StopBits := Value;
  ApplyLine(Line, 'stopBits');
end;

procedure TGXSerial.SetHandshake(Value: THandshake);
var
  Line: TGXSerialLine;
begin
  if Value = FLine.Handshake then
    Exit;
  Line := FLine;
  Line.Handshake := Value;
  ApplyLine(Line, 'handshake');
end;

procedure TGXSerial.SetDtrEnable(Value: Boolean);
var
  Line: TGXSerialLine;
begin
  if Value = FLine.DtrEnable then
    Exit;
  Line := FLine;
  Line.DtrEnable := Value;
  ApplyLine(Line, 'dtrEnable');
end;

procedure TGXSerial.SetRtsEnable(Value: Boolean);
var
  Line: TGXSerialLine;
begin
  if Value = FLine.RtsEnable then
    Exit;
  Line := FLine;
  Line.RtsEnable := Value;
  ApplyLine(Line, 'rtsEnable');
end;

procedure TGXSerial.SetBreakState(Value: Boolean);
begin
  Device.SetBreakState(Value);
end;

function TGXSerial.GetBytesToRead: Integer;
begin
  Result := Device.Status(ssInput);
end;

function TGXSerial.GetBytesToWrite: Integer;
begin
  Result := Device.Status(ssOutput);
end;

function TGXSerial.GetCDHolding: Boolean;
begin
  Result := Device.Status(ssCarrier) <> 0;
end;

function TGXSerial.GetCtsHolding: Boolean;
begin
  Result := Device.Status(ssCts) <> 0;
end;

function TGXSerial.GetDsrHolding: Boolean;
begin
  Result := Device.Status(ssDsr) <> 0;
end;

function TGXSerial.GetValidationErrors: TGXValidationErrors;
var
  Errors: TGXValidationErrors;

  procedure Add(const Field, Code: string; Id: TGXSerialMessage);
  var
    N: Integer;
  begin
    N := Length(Errors);
    SetLength(Errors, N + 1);
    Errors[N].PropertyName := Field;
    Errors[N].Code := Code;
    Errors[N].Message := SerialMessage(Id);
  end;

begin
  Errors := nil;
  if Trim(GetName) = '' then
    Add('PortName', 'Required', smPort);
  if BaudRate <= 0 then
    Add('BaudRate', 'InvalidValue', smLine);
  if (DataBits < 5) or (DataBits > 8) then
    Add('DataBits', 'InvalidValue', smLine);
  if not (StopBits in [sbOne..sbOnePointFive]) then
    Add('StopBits', 'InvalidValue', smLine);
  if not (Parity in [paNone..paSpace]) then
    Add('Parity', 'InvalidValue', smLine);
  if not (Handshake in [hsNone..hsRequestToSendXOnXOff]) then
    Add('Handshake', 'InvalidValue', smLine);
  Result := Errors;
end;

procedure TGXSerial.WriteSettings(Fields: TGXSettings; Xml: Boolean);
begin
  if Xml then
  begin
    Fields.SetText('Port', GetName);
    Fields.SetInteger('Bps', BaudRate);
    Fields.SetInteger('ByteSize', DataBits);
  end
  else
  begin
    Fields.SetText('PortName', GetName);
    Fields.SetInteger('BaudRate', BaudRate);
    Fields.SetInteger('DataBits', DataBits);
  end;
  Fields.SetInteger('StopBits', Ord(StopBits) + 1);
  Fields.SetInteger('Parity', Ord(Parity));
  Fields.SetInteger('Handshake', Ord(Handshake));
  if Xml then
  begin
    Fields.SetText('DtrEnable', LowerCase(BoolToStr(DtrEnable, True)));
    Fields.SetText('RtsEnable', LowerCase(BoolToStr(RtsEnable, True)));
  end
  else
  begin
    Fields.SetBoolean('DtrEnable', DtrEnable);
    Fields.SetBoolean('RtsEnable', RtsEnable);
  end;
end;

procedure TGXSerial.ApplySettings(Fields: TGXSettings);
var
  Line: TGXSerialLine;
  Legacy: Boolean;
  Stops: Integer;

  function Number(const Field: string; Default: Integer; MinValue: Integer = Low(Integer);
    MaxValue: Integer = High(Integer)): Integer;
  var
    N: Int64;
  begin
    N := Fields.GetInteger(Field, Default);
    if (N < MinValue) or (N > MaxValue) then
      raise EConvertError.Create(SerialMessage(smLine));
    Result := Integer(N);
  end;

begin
  Legacy := not (Fields.Contains('Bps') or Fields.Contains('ByteSize') or
    Fields.Contains('PortName') or Fields.Contains('Handshake') or
    Fields.Contains('DtrEnable') or Fields.Contains('RtsEnable'));
  if Legacy then
    Stops := Number('StopBits', 0, 0, 2)
  else
    Stops := Number('StopBits', 1, 1, 3) - 1;
  Line.StopBits := TStopBits(Stops);
  Line.BaudRate := Number('Bps', Number('BaudRate', 9600));
  Line.DataBits := Number('ByteSize', Number('DataBits', 8));
  Line.Parity := TParity(Number('Parity', 0, 0, Ord(High(TParity))));
  Line.Handshake := THandshake(Number('Handshake', 0, 0, Ord(High(THandshake))));
  Line.DtrEnable := Fields.GetBoolean('DtrEnable', True);
  Line.RtsEnable := Fields.GetBoolean('RtsEnable', True);
  FPort := Fields.GetText('Port', Fields.GetText('PortName'));
  FLine := Line;
end;

function TGXSerial.Current: IGXSerialDriver;
begin
  FGuard.Acquire;
  try
    Result := FDriver;
  finally
    FGuard.Release;
  end;
end;

function TGXSerial.Device: IGXSerialDriver;
begin
  Result := Current;
  if (Result = nil) or not Result.IsOpen then
    raise EGXSerialError.Create(SerialMessage(smClosed));
end;

function TGXSerial.IsOpen: Boolean;
var
  Driver: IGXSerialDriver;
begin
  Driver := Current;
  Result := (Driver <> nil) and Driver.IsOpen;
end;

procedure TGXSerial.Open;
var
  Driver: IGXSerialDriver;
begin
  if FOpening or FClosing or (Assigned(FReader) and
    (FReader.ThreadID = TThread.CurrentThread.ThreadID)) then
    raise EInvalidOp.Create(SerialMessage(smReopen));
  FOpening := True;
  try
    Close;
    Validate;
    if Assigned(FFactory) then
      Driver := FFactory()
    else
      Driver := CreateNativeDriver;
    if Driver = nil then
      raise EGXSerialError.Create(SerialMessage(smClosed));
    State(msOpening);
    try
      Driver.Open(GetName, FLine);
      if not Driver.IsOpen then
        raise EGXSerialError.Create(SerialMessage(smClosed));
      StartSession;
      FGuard.Acquire;
      try
        FDriver := Driver;
      finally
        FGuard.Release;
      end;
      State(msOpen);
      FGuard.Acquire;
      try
        if FDriver = Driver then
        begin
          FReader := TSerialReader.Create(Self);
          FReader.Start;
        end;
      finally
        FGuard.Release;
      end;
    except
      if Current <> nil then
        Close
      else
      begin
        EndSession;
        Driver.Close;
        State(msClosed);
      end;
      raise;
    end;
  finally
    FOpening := False;
  end;
end;

procedure TGXSerial.ReaderLoop;
var
  Driver: IGXSerialDriver;
  Data: TBytes;
begin
  Driver := Current;
  if Driver = nil then
    Exit;
  try
    try
      while (Current = Driver) and Driver.Read(Data) do
      begin
        if Current <> Driver then
          Break;
        if Length(Data) > 0 then
          Publish(Data, GetName);
      end;
    except
      on E: Exception do
        if Current = Driver then
        begin
          Buffer.SetException(E);
          ReportError(E);
        end;
    end;
  finally
    if Current = Driver then
      Stop(True);
  end;
end;

procedure TGXSerial.JoinReader;
var
  Reader: TThread;
begin
  FGuard.Acquire;
  try
    Reader := FReader;
    if (Reader = nil) or (Reader.ThreadID = TThread.CurrentThread.ThreadID) then
      Exit;
    FReader := nil;
  finally
    FGuard.Release;
  end;
  Reader.WaitFor;
  Reader.Free;
end;

procedure TGXSerial.Stop(Finished: Boolean);
var
  Driver: IGXSerialDriver;
begin
  FGuard.Acquire;
  try
    Driver := FDriver;
    if Driver = nil then
      Exit;
    FClosing := True;
    FDriver := nil;
  finally
    FGuard.Release;
  end;
  try
    if Finished then
      Buffer.Finish
    else
      EndSession;
    State(msClosing);
    Driver.Close;
    // The stop signal must reach blocked native writes before waiting for them.
    FWriter.Acquire;
    FWriter.Release;
    State(msClosed);
  finally
    FClosing := False;
  end;
end;

procedure TGXSerial.Close;
begin
  try
    Stop(False);
  finally
    JoinReader;
  end;
end;

procedure TGXSerial.Send(const Data: TBytes; const Receiver: string);
var
  Driver: IGXSerialDriver;
  Offset, N: Integer;
begin
  {$IFDEF CPU64}
  if Length(Data) > MaxInt then
    raise EArgumentException.Create(SerialMessage(smWrite));
  {$ENDIF}
  Driver := Device;
  FWriter.Acquire;
  try
    Offset := 0;
    while Offset < Length(Data) do
    begin
      if Current <> Driver then
        raise EGXSerialError.Create(SerialMessage(smClosed));
      N := Driver.Write(Data, Offset);
      if (N <= 0) or (N > Length(Data) - Offset) then
        raise EGXSerialError.Create(SerialMessage(smWrite));
      Inc(Offset, N);
    end;
  finally
    FWriter.Release;
  end;
  if Current = Driver then
    SentData(Data);
end;

end.
