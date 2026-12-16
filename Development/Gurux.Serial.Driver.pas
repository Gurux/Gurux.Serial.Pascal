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

/// Shared line configuration and injectable serial device contract.
unit Gurux.Serial.Driver;

interface

uses SysUtils, Gurux.Common.Types;

type
  /// A line configuration snapshot. Drivers must reject unsupported combinations.
  TGXSerialLine = record
    /// Requested bits per second.
    BaudRate: Integer;
    /// Number of data bits per character, 5 through 8.
    DataBits: Integer;
    /// Character parity.
    Parity: TParity;
    /// Gurux zero-based stop-bit identifier.
    StopBits: TStopBits;
    /// Software and/or RTS/CTS flow control.
    Handshake: THandshake;
    /// Requested manual RTS level when hardware handshaking is off.
    RtsEnable: Boolean;
    /// Requested data terminal ready level.
    DtrEnable: Boolean;
    /// Standard 9600 8N1 with both outputs enabled and no flow control.
    class function Defaults: TGXSerialLine; static;
  end;

  /// Managed result of serial port enumeration.
  TGXPortNames = array of string;
  /// Common baud rates independent of the installed driver.
  TGXBaudRates = array of Integer;
  /// Query identifiers for native queues and modem inputs.
  TGXSerialStatus = (ssInput, ssOutput, ssCarrier, ssCts, ssDsr);
  /// Serial transport failure independent of the native error mechanism.
  EGXSerialError = class(EInOutError);

  /// One driver per open. Read and Write may overlap. Close must interrupt both.
  /// Retain the native handle until outstanding calls have released their references.
  IGXSerialDriver = interface
    /// Open the port exclusively and apply the complete line configuration.
    procedure Open(const Port: string; const Line: TGXSerialLine);
    /// Interrupt pending operations. Repeated calls are safe.
    procedure Close;
    /// True until close is requested or the connection is lost.
    function IsOpen: Boolean;
    /// Apply changes before the media commits its cached property values.
    procedure Configure(const Line: TGXSerialLine);
    /// Block for a chunk. Return False at close or EOF. The caller owns Data.
    function Read(out Data: TBytes): Boolean;
    /// Write from a validated offset. Return the actual byte count, possibly partial.
    function Write(const Data: TBytes; Offset: Integer): Integer;
    /// Assert or release the transmit break signal.
    procedure SetBreakState(Value: Boolean);
    /// Native queue length in bytes or 0/1 for a modem input.
    function Status(Item: TGXSerialStatus): Integer;
  end;

  /// Borrowed factory method. Each invocation must return a fresh driver.
  TGXSerialDriverFactory = function: IGXSerialDriver of object;

  /// Diagnostics shared by the device layer and media facade.
  TGXSerialMessage = (smPort, smLine, smClosed, smWrite, smTimeout, smReopen,
    smUnsupported, smNative, smRead);

/// Select Finnish or English diagnostics using the process locale.
function SerialMessage(Id: TGXSerialMessage): string;
/// Validate line format before handing a configuration to the native API.
procedure CheckLine(const Line: TGXSerialLine);
/// Raise a localized transport error carrying the OS operation and numeric code.
procedure SerialFailure(const Operation: string; Code: Integer);

implementation

resourcestring
  SPort = 'Invalid port name.';
  SPortFi = 'Virheellinen portin nimi.';
  SLine = 'Invalid serial line settings.';
  SLineFi = 'Virheelliset sarjaporttiasetukset.';
  SClosed = 'Serial port is not open.';
  SClosedFi = 'Sarjaportti ei ole auki.';
  SWrite = 'Serial write failed.';
  SWriteFi = 'Sarjaporttiin kirjoittaminen ep'#228'onnistui.';
  STimeout = 'Serial write timed out.';
  STimeoutFi = 'Sarjaporttiin kirjoittamisen aikakatkaisu.';
  SReopen = 'Reopen the port from the owner thread after the callback returns.';
  SReopenFi = 'Avaa portti uudelleen omistajas'#228'ikeest'#228' tapahtumakutsun j'#228'lkeen.';
  SUnsupported = 'The serial driver does not support this setting.';
  SUnsupportedFi = 'Sarjaporttiajuri ei tue t'#228't'#228' asetusta.';
  SNative = '%s failed with operating system error %d.';
  SNativeFi = '%s ep'#228'onnistui. J'#228'rjestelm'#228'virhe %d.';
  SRead = 'Serial read failed.';
  SReadFi = 'Sarjaportista lukeminen ep'#228'onnistui.';

function SerialMessage(Id: TGXSerialMessage): string;
var
  Locale: string;
begin
  Locale := GetEnvironmentVariable('LANGUAGE');
  if Locale = '' then
    Locale := GetEnvironmentVariable('LC_ALL');
  if Locale = '' then
    Locale := GetEnvironmentVariable('LC_MESSAGES');
  if Locale = '' then
    Locale := GetEnvironmentVariable('LANG');
  Locale := LowerCase(Locale);
  if (Locale = 'fi') or (Pos('fi_', Locale) = 1) or (Pos('fi-', Locale) = 1) or
    (Pos('fi.', Locale) = 1) or (Pos('fi:', Locale) = 1) then
    case Id of
      smPort: Exit(SPortFi);
      smLine: Exit(SLineFi);
      smClosed: Exit(SClosedFi);
      smWrite: Exit(SWriteFi);
      smTimeout: Exit(STimeoutFi);
      smReopen: Exit(SReopenFi);
      smUnsupported: Exit(SUnsupportedFi);
      smNative: Exit(SNativeFi);
      smRead: Exit(SReadFi);
    end;
  case Id of
    smPort: Result := SPort;
    smLine: Result := SLine;
    smClosed: Result := SClosed;
    smWrite: Result := SWrite;
    smTimeout: Result := STimeout;
    smReopen: Result := SReopen;
    smUnsupported: Result := SUnsupported;
    smNative: Result := SNative;
    smRead: Result := SRead;
  else
    Result := '';
  end;
end;

procedure SerialFailure(const Operation: string; Code: Integer);
begin
  raise EGXSerialError.CreateFmt(SerialMessage(smNative), [Operation, Code]);
end;

procedure CheckLine(const Line: TGXSerialLine);
begin
  if (Line.BaudRate <= 0) or (Line.DataBits < 5) or (Line.DataBits > 8) or
    not (Line.Parity in [paNone..paSpace]) or not (Line.StopBits in [sbOne..sbOnePointFive]) or
    not (Line.Handshake in [hsNone..hsRequestToSendXOnXOff]) then
    raise EArgumentException.Create(SerialMessage(smLine));
end;

class function TGXSerialLine.Defaults: TGXSerialLine;
begin
  Result.BaudRate := 9600;
  Result.DataBits := 8;
  Result.Parity := paNone;
  Result.StopBits := sbOne;
  Result.Handshake := hsNone;
  Result.DtrEnable := True;
  Result.RtsEnable := True;
end;

end.
