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

/// Free Pascal Linux serial driver with nonblocking descriptors and a wake pipe.
unit Gurux.Serial.Linux;

interface

uses Gurux.Serial.Driver;

/// Allocate a closed termios driver for one session.
function CreateNativeDriver: IGXSerialDriver;
/// Enumerate serial device nodes that have a corresponding sysfs device.
function NativePortNames: TGXPortNames;

implementation

uses BaseUnix, Termio, SysUtils, Classes, Gurux.Common.Types;

const
  StickParity = Cardinal($40000000);
  HardwareFlow = Cardinal($80000000);
  AssertBreak = $5427;
  ReleaseBreak = $5428;

type
  TLinuxDriver = class(TInterfacedObject, IGXSerialDriver)
  private
    FPort: cint;
    FWake: TFilDes;
    FStopped: LongInt;
    FExclusive: Boolean;
    function WaitReady(Events: SmallInt; Timeout: Integer): Boolean;
    procedure OutputSignal(Mask: cint; Enabled: Boolean);
  public
    constructor Create;
    destructor Destroy; override;
    procedure Open(const Port: string; const Line: TGXSerialLine);
    procedure Close;
    function IsOpen: Boolean;
    procedure Configure(const Line: TGXSerialLine);
    function Read(out Data: TBytes): Boolean;
    function Write(const Data: TBytes; Offset: Integer): Integer;
    procedure SetBreakState(Value: Boolean);
    function Status(Item: TGXSerialStatus): Integer;
  end;

function CreateNativeDriver: IGXSerialDriver;
begin
  Result := TLinuxDriver.Create;
end;

function NativePortNames: TGXPortNames;
const
  Patterns: array[0..6] of string = ('ttyS*', 'ttyUSB*', 'ttyXRUSB*',
    'ttyACM*', 'ttyAMA*', 'rfcomm*', 'ttyAP*');
var
  Pattern: string;
  Search: TSearchRec;
  Names: TStringList;
  I: Integer;
begin
  Result := nil;
  Names := TStringList.Create;
  try
    for Pattern in Patterns do
    begin
      if FindFirst('/dev/' + Pattern, faAnyFile, Search) = 0 then
      begin
        try
          repeat
            if DirectoryExists('/sys/class/tty/' + Search.Name + '/device') then
              Names.Add('/dev/' + Search.Name);
          until FindNext(Search) <> 0;
        finally
          FindClose(Search);
        end;
      end;
    end;
    Names.Sort;
    SetLength(Result, Names.Count);
    for I := 0 to Names.Count - 1 do
      Result[I] := Names[I];
  finally
    Names.Free;
  end;
end;

constructor TLinuxDriver.Create;
begin
  inherited Create;
  FPort := -1;
  FWake[0] := -1;
  FWake[1] := -1;
  if fpPipe(FWake) <> 0 then
    SerialFailure('pipe', fpGetErrno);
end;

destructor TLinuxDriver.Destroy;
begin
  Close;
  if FPort >= 0 then
  begin
    if FExclusive then
      fpIOCtl(FPort, TIOCNXCL, nil);
    fpClose(FPort);
  end;
  if FWake[0] >= 0 then fpClose(FWake[0]);
  if FWake[1] >= 0 then fpClose(FWake[1]);
  inherited Destroy;
end;

procedure TLinuxDriver.Open(const Port: string; const Line: TGXSerialLine);
begin
  CheckLine(Line);
  FPort := fpOpen(Port, O_RDWR or O_NOCTTY or O_NONBLOCK);
  if FPort < 0 then
    SerialFailure('open', fpGetErrno);
  if fpIOCtl(FPort, TIOCEXCL, nil) <> 0 then
    SerialFailure('TIOCEXCL', fpGetErrno);
  FExclusive := True;
  Configure(Line);
end;

procedure TLinuxDriver.Close;
var
  B: Byte;
begin
  B := 1;
  if (InterlockedExchange(FStopped, 1) = 0) and (FWake[1] >= 0) then
    while (fpWrite(FWake[1], B, 1) < 0) and (fpGetErrno = ESysEINTR) do
    begin
      // Only the first close writes. Leave the byte queued to wake both directions.
    end;
end;

function TLinuxDriver.IsOpen: Boolean;
begin
  Result := (FPort >= 0) and (InterlockedCompareExchange(FStopped, 0, 0) = 0);
end;

function Speed(Rate: Integer): Cardinal;
begin
  case Rate of
    50: Result := B50;
    75: Result := B75;
    110: Result := B110;
    134: Result := B134;
    150: Result := B150;
    200: Result := B200;
    300: Result := B300;
    600: Result := B600;
    1200: Result := B1200;
    1800: Result := B1800;
    2400: Result := B2400;
    4800: Result := B4800;
    9600: Result := B9600;
    19200: Result := B19200;
    38400: Result := B38400;
    57600: Result := B57600;
    115200: Result := B115200;
    230400: Result := B230400;
    460800: Result := B460800;
    500000: Result := $1005;
    576000: Result := $1006;
    921600: Result := $1007;
    1000000: Result := $1008;
    1152000: Result := $1009;
    1500000: Result := $100A;
    2000000: Result := $100B;
    2500000: Result := $100C;
    3000000: Result := $100D;
    3500000: Result := $100E;
    4000000: Result := $100F;
  else
    raise EArgumentException.Create(SerialMessage(smUnsupported));
  end;
end;

procedure TLinuxDriver.OutputSignal(Mask: cint; Enabled: Boolean);
var
  Request: TIOCtlRequest;
begin
  if Enabled then Request := TIOCMBIS else Request := TIOCMBIC;
  // Unix pseudo-terminals may have no modem-control lines.
  if (fpIOCtl(FPort, Request, @Mask) < 0) and (fpGetErrno <> ESysENOTTY) then
    SerialFailure('TIOCMBIS/TIOCMBIC', fpGetErrno);
end;

procedure TLinuxDriver.Configure(const Line: TGXSerialLine);
const
  Sizes: array[5..8] of Cardinal = (CS5, CS6, CS7, CS8);
var
  State, Old: Termios;
  Rate: Cardinal;
begin
  CheckLine(Line);
  Rate := Speed(Line.BaudRate);
  if TCGetAttr(FPort, Old) <> 0 then
    SerialFailure('tcgetattr', fpGetErrno);
  State := Old;
  CFMakeRaw(State);
  State.c_iflag := 0;
  State.c_oflag := 0;
  State.c_lflag := 0;
  State.c_cflag := CLOCAL or CREAD or Sizes[Line.DataBits];
  if Line.StopBits <> sbOne then
    State.c_cflag := State.c_cflag or CSTOPB;
  if Line.Parity <> paNone then
  begin
    State.c_cflag := State.c_cflag or PARENB;
    State.c_iflag := State.c_iflag or INPCK;
    if Line.Parity in [paOdd, paMark] then
      State.c_cflag := State.c_cflag or PARODD;
    if Line.Parity in [paSpace, paMark] then
      State.c_cflag := State.c_cflag or StickParity;
  end;
  if Line.Handshake in [hsXOnXOff, hsRequestToSendXOnXOff] then
    State.c_iflag := State.c_iflag or IXON or IXOFF;
  if Line.Handshake in [hsRequestToSend, hsRequestToSendXOnXOff] then
    State.c_cflag := State.c_cflag or HardwareFlow;
  State.c_cc[VMIN] := 1;
  State.c_cc[VTIME] := 0;
  CFSetISpeed(State, Rate);
  CFSetOSpeed(State, Rate);
  if TCSetAttr(FPort, TCSANOW, State) <> 0 then
    SerialFailure('tcsetattr', fpGetErrno);
  try
    if not (Line.Handshake in [hsRequestToSend, hsRequestToSendXOnXOff]) then
      OutputSignal(TIOCM_RTS, Line.RtsEnable);
    OutputSignal(TIOCM_DTR, Line.DtrEnable);
  except
    TCSetAttr(FPort, TCSANOW, Old);
    raise;
  end;
end;

procedure TLinuxDriver.SetBreakState(Value: Boolean);
var
  Request: TIOCtlRequest;
begin
  if Value then Request := AssertBreak else Request := ReleaseBreak;
  if fpIOCtl(FPort, Request, nil) <> 0 then
    SerialFailure('TIOCSBRK/TIOCCBRK', fpGetErrno);
end;

function TLinuxDriver.Status(Item: TGXSerialStatus): Integer;
const
  Requests: array[TGXSerialStatus] of TIOCtlRequest =
    (FIONREAD, TIOCOUTQ, TIOCMGET, TIOCMGET, TIOCMGET);
var
  Bits: cint;
begin
  Bits := 0;
  if fpIOCtl(FPort, Requests[Item], @Bits) <> 0 then
    SerialFailure('ioctl', fpGetErrno);
  case Item of
    ssCarrier: Result := Ord((Bits and TIOCM_CAR) <> 0);
    ssCts: Result := Ord((Bits and TIOCM_CTS) <> 0);
    ssDsr: Result := Ord((Bits and TIOCM_DSR) <> 0);
  else
    Result := Bits;
  end;
end;

function TLinuxDriver.WaitReady(Events: SmallInt; Timeout: Integer): Boolean;
var
  Fds: array[0..1] of TPollFD;
  N: Integer;
begin
  FillChar(Fds, SizeOf(Fds), 0);
  Fds[0].fd := FWake[0];
  Fds[0].events := POLLIN;
  Fds[1].fd := FPort;
  Fds[1].events := Events;
  repeat
    N := fpPoll(@Fds[0], 2, Timeout);
  until (N >= 0) or (fpGetErrno <> ESysEINTR);
  if N < 0 then
    SerialFailure('poll', fpGetErrno);
  if N = 0 then
    raise EGXTimeoutException.Create(SerialMessage(smTimeout));
  Result := (Fds[0].revents = 0) and ((Fds[1].revents and Events) <> 0);
end;

function TLinuxDriver.Read(out Data: TBytes): Boolean;
var
  N: Integer;
begin
  Data := nil;
  while WaitReady(POLLIN, -1) do
  begin
    SetLength(Data, 4096);
    N := fpRead(FPort, Data[0], Length(Data));
    if N >= 0 then
    begin
      SetLength(Data, N);
      Exit(N > 0);
    end;
    if not (fpGetErrno in [ESysEAGAIN, ESysEINTR]) then
      SerialFailure('read', fpGetErrno);
  end;
  Result := False;
end;

function TLinuxDriver.Write(const Data: TBytes; Offset: Integer): Integer;
var
  N: Integer;
begin
  if (Offset < 0) or (Offset >= Length(Data)) then
    raise EArgumentException.Create(SerialMessage(smWrite));
  while WaitReady(POLLOUT, 1000) do
  begin
    N := fpWrite(FPort, Data[Offset], Length(Data) - Offset);
    if N >= 0 then
      Exit(N);
    if not (fpGetErrno in [ESysEAGAIN, ESysEINTR]) then
      SerialFailure('write', fpGetErrno);
  end;
  Result := 0;
end;

end.
