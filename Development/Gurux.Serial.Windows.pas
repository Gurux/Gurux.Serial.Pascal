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

/// Windows serial adapter using cancellable overlapped reads and writes.
unit Gurux.Serial.Windows;

interface

uses Gurux.Serial.Driver;

/// Allocate a closed Windows COM driver for one session.
function CreateNativeDriver: IGXSerialDriver;
/// Enumerate COM names from the system device map without opening them.
function NativePortNames: TGXPortNames;

implementation

uses SysUtils, Classes, {$IFDEF FPC}Windows, Registry{$ELSE}Winapi.Windows, System.Win.Registry{$ENDIF},
  Gurux.Common.Types;

type
  TWindowsDriver = class(TInterfacedObject, IGXSerialDriver)
  private
    FPort, FStop: THandle;
    function Transfer(var Data; Size: Integer; Writing: Boolean): Integer;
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

function CancelNativeIo(Handle: THandle; Operation: POverlapped): BOOL;
  stdcall; external 'kernel32.dll' name 'CancelIoEx';

function CreateNativeDriver: IGXSerialDriver;
begin
  Result := TWindowsDriver.Create;
end;

function NativePortNames: TGXPortNames;
var
  RegistryKey: TRegistry;
  Values: TStringList;
  I: Integer;
begin
  Result := nil;
  RegistryKey := TRegistry.Create(KEY_READ);
  try
    RegistryKey.RootKey := HKEY_LOCAL_MACHINE;
    if not RegistryKey.OpenKeyReadOnly('HARDWARE\DEVICEMAP\SERIALCOMM') then
      Exit;
    Values := TStringList.Create;
    try
      RegistryKey.GetValueNames(Values);
      SetLength(Result, Values.Count);
      for I := 0 to Values.Count - 1 do
        Result[I] := RegistryKey.ReadString(Values[I]);
    finally
      Values.Free;
    end;
  finally
    RegistryKey.Free;
  end;
end;

constructor TWindowsDriver.Create;
begin
  inherited Create;
  FPort := INVALID_HANDLE_VALUE;
  FStop := CreateEvent(nil, True, False, nil);
  if FStop = 0 then
    SerialFailure('CreateEvent', GetLastError);
end;

destructor TWindowsDriver.Destroy;
begin
  Close;
  if FPort <> INVALID_HANDLE_VALUE then
    CloseHandle(FPort);
  if FStop <> 0 then
    CloseHandle(FStop);
  inherited Destroy;
end;

function TWindowsDriver.IsOpen: Boolean;
begin
  Result := (FPort <> INVALID_HANDLE_VALUE) and
    (WaitForSingleObject(FStop, 0) = WAIT_TIMEOUT);
end;

procedure TWindowsDriver.Open(const Port: string; const Line: TGXSerialLine);
var
  Device: string;
  Timeouts: TCommTimeouts;
  I: Integer;
begin
  Device := UpperCase(Trim(Port));
  if Copy(Device, 1, 4) = '\\.\' then
    Delete(Device, 1, 4);
  if (Length(Device) < 4) or (Copy(Device, 1, 3) <> 'COM') then
    raise EArgumentException.Create(SerialMessage(smPort));
  for I := 4 to Length(Device) do
    if not CharInSet(Device[I], ['0'..'9']) then
      raise EArgumentException.Create(SerialMessage(smPort));
  CheckLine(Line);
  Device := '\\.\' + Device;
  FPort := CreateFile(PChar(Device), GENERIC_READ or GENERIC_WRITE, 0, nil,
    OPEN_EXISTING, FILE_FLAG_OVERLAPPED, 0);
  if FPort = INVALID_HANDLE_VALUE then
    SerialFailure('CreateFile', GetLastError);
  FillChar(Timeouts, SizeOf(Timeouts), 0);
  if not SetCommTimeouts(FPort, Timeouts) then
    SerialFailure('SetCommTimeouts', GetLastError);
  Configure(Line);
end;

procedure TWindowsDriver.Close;
begin
  if FStop <> 0 then
    SetEvent(FStop);
  // Outstanding operations drain their own OVERLAPPED before releasing the driver.
end;

procedure TWindowsDriver.Configure(const Line: TGXSerialLine);
const
  BinaryFlag = 1;
  ParityFlag = 2;
  OutCts = 4;
  DtrOn = $10;
  XonXoff = $300;
  RtsOn = $1000;
  RtsHandshake = $2000;
  Stops: array[TStopBits] of Byte = (0, 2, 1);
var
  State: TDCB;
begin
  CheckLine(Line);
  FillChar(State, SizeOf(State), 0);
  State.DCBlength := SizeOf(State);
  if not GetCommState(FPort, State) then
    SerialFailure('GetCommState', GetLastError);
  State.BaudRate := Line.BaudRate;
  State.ByteSize := Byte(Line.DataBits);
  State.Parity := Ord(Line.Parity);
  State.StopBits := Stops[Line.StopBits];
  State.Flags := BinaryFlag;
  if Line.Parity <> paNone then
    State.Flags := State.Flags or ParityFlag;
  if Line.DtrEnable then
    State.Flags := State.Flags or DtrOn;
  if Line.Handshake in [hsXOnXOff, hsRequestToSendXOnXOff] then
    State.Flags := State.Flags or XonXoff;
  if Line.Handshake in [hsRequestToSend, hsRequestToSendXOnXOff] then
    State.Flags := State.Flags or OutCts or RtsHandshake
  else if Line.RtsEnable then
    State.Flags := State.Flags or RtsOn;
  State.XonChar := #17;
  State.XoffChar := #19;
  if not SetCommState(FPort, State) then
    SerialFailure('SetCommState', GetLastError);
end;

procedure TWindowsDriver.SetBreakState(Value: Boolean);
begin
  if Value then
  begin
    if not SetCommBreak(FPort) then
      SerialFailure('SetCommBreak', GetLastError);
  end
  else if not ClearCommBreak(FPort) then
    SerialFailure('ClearCommBreak', GetLastError);
end;

function TWindowsDriver.Status(Item: TGXSerialStatus): Integer;
var
  Bits: DWORD;
  Queues: TComStat;
begin
  if Item in [ssInput, ssOutput] then
  begin
    if not ClearCommError(FPort, Bits, @Queues) then
      SerialFailure('ClearCommError', GetLastError);
    if Item = ssInput then
      Exit(Queues.cbInQue);
    Exit(Queues.cbOutQue);
  end;
  if not GetCommModemStatus(FPort, Bits) then
    SerialFailure('GetCommModemStatus', GetLastError);
  case Item of
    ssCarrier: Result := Ord((Bits and MS_RLSD_ON) <> 0);
    ssCts: Result := Ord((Bits and MS_CTS_ON) <> 0);
    ssDsr: Result := Ord((Bits and MS_DSR_ON) <> 0);
  else
    Result := 0;
  end;
end;

function TWindowsDriver.Transfer(var Data; Size: Integer; Writing: Boolean): Integer;
var
  Op: TOverlapped;
  Handles: array[0..1] of THandle;
  Done, Code, WaitStatus, Timeout: DWORD;
  Immediate: Boolean;
begin
  Result := 0;
  if not IsOpen then
    Exit;
  FillChar(Op, SizeOf(Op), 0);
  Op.hEvent := CreateEvent(nil, True, False, nil);
  if Op.hEvent = 0 then
    SerialFailure('CreateEvent', GetLastError);
  try
    Done := 0;
    if Writing then
      Immediate := WriteFile(FPort, Data, Size, Done, @Op)
    else
      Immediate := ReadFile(FPort, Data, Size, Done, @Op);
    if not Immediate then
    begin
      Code := GetLastError;
      if Code <> ERROR_IO_PENDING then
        SerialFailure('ReadFile/WriteFile', Code);
      Handles[0] := FStop;
      Handles[1] := Op.hEvent;
      Timeout := INFINITE;
      if Writing then
        Timeout := 1000;
      WaitStatus := WaitForMultipleObjects(2, @Handles[0], False, Timeout);
      if WaitStatus <> WAIT_OBJECT_0 + 1 then
      begin
        Code := GetLastError;
        CancelNativeIo(FPort, @Op);
        GetOverlappedResult(FPort, Op, Done, True);
        if WaitStatus = WAIT_OBJECT_0 then
          Exit;
        if WaitStatus = WAIT_TIMEOUT then
          raise EGXTimeoutException.Create(SerialMessage(smTimeout));
        SerialFailure('WaitForMultipleObjects', Code);
      end;
      if not GetOverlappedResult(FPort, Op, Done, True) then
        SerialFailure('GetOverlappedResult', GetLastError);
    end;
    Result := Done;
  finally
    CloseHandle(Op.hEvent);
  end;
end;

function TWindowsDriver.Read(out Data: TBytes): Boolean;
var
  Count: Integer;
begin
  Data := nil;
  if not IsOpen then
    Exit(False);
  Count := Status(ssInput);
  if Count < 1 then
    Count := 1
  else if Count > 4096 then
    Count := 4096;
  SetLength(Data, Count);
  Count := Transfer(Data[0], Count, False);
  SetLength(Data, Count);
  Result := IsOpen;
end;

function TWindowsDriver.Write(const Data: TBytes; Offset: Integer): Integer;
var
  Count: Integer;
begin
  if (Offset < 0) or (Offset >= Length(Data)) then
    raise EArgumentException.Create(SerialMessage(smWrite));
  if Length(Data) - Offset > 65536 then
    Count := 65536
  else
    Count := Length(Data) - Offset;
  Result := Transfer(Data[Offset], Count, True);
end;

end.
