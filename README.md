# Gurux.Serial.Pascal

Serial media for Free Pascal (Windows and Linux) and Delphi (Windows). This library uses the sibling Gurux.Common.Pascal project for media interfaces, buffered reception, transactions, event delivery, tracing, counters and settings. It has no dependency on a DLMS implementation.

## Build

Place Gurux.Common.Pascal and Gurux.Serial.Pascal under the same directory. Add both Development directories to the compiler unit path. Free Pascal uses Delphi mode with RTL, FCL-Base, FCL-XML and FCL-JSON. On Linux, put cthreads and cwstring first in the program uses clause. For Delphi, compile the units directly or build GuruxCommon.dpk followed by GuruxSerial.dpk. The serial settings reader uses TGXSettings.Contains from the updated common library.

## Request and reply

This example sends a request to an echo device. Use only a port connected to a suitable test endpoint.

```pascal
program SerialExample;

{$IFNDEF FPC}{$APPTYPE CONSOLE}{$ENDIF}

uses
  {$IFDEF UNIX}cthreads, cwstring,{$ENDIF}
  SysUtils, Gurux.Common, Gurux.Common.Media, Gurux.Common.Async,
  Gurux.Common.Receive, Gurux.Serial;

var
  Port: IGXSerial;
  Args: TReceiveParameters;
  Gate: TTransactionGate;
begin
  Port := TGXSerial.Create(ParamStr(1), 9600);
  Args := TReceiveParameters.Create;
  try
    Args.WaitTime := 2000;
    Args.Eop := TBytes.Create(13, 10);
    Port.Open;
    try
      Gate := Port.BeginSynchronous;
      try
        Port.Send(TGXCommon.ToBytes('hello'#13#10));
        if Port.Receive(Args) then
          WriteLn(TGXCommon.ToHex(Args.Reply, False));
      finally
        Gate.Release;
      end;
    finally
      Port.Close;
    end;
  finally
    Args.Free;
  end;
end.
```

Open starts a single reader. Defaults are 9600 baud, 8 data bits, no parity, one stop bit, no handshaking and both DTR and RTS enabled. Opening a port or probing availability can change signal levels. Hardware flow control takes precedence over manual RTS. Port or PortName selects the next device. Other line settings are applied to an open driver before the cached value and property notification change.

Acquire the gate **before** sending so immediate replies enter the synchronous buffer. Receive accepts a byte count, a delimiter, alternative delimiters or AllData. WaitTime is in milliseconds. Use zero to poll or -1 for no deadline. Reply accumulates bytes across calls. Set it to nil before the next independent reply. Outside a transaction, AddListener subscriptions receive packets on the publishing thread. Use the media Eop property for event framing.

Keep an IGXSerial reference alive through Close and all pending operations. Endpoint returns a borrowed TGXSerial reference. Serialize configuration and lifecycle changes on the owner thread. Avoid blocking a receive callback or destroying the object inside one. Close from a callback is supported. Reopen from the owner thread after the callback returns.

AsAsync exposes OpenAsync, SendAsync, ReceiveAsync, BeginSynchronousAsync and CloseAsync. Each returns a caller-owned TGXOperation. Keep its inputs alive, call Await to observe the result or exception and Free the operation in a finally block. Cancel wakes pending reads. An open that finishes after cancellation closes its late handle. Close interrupts native I/O. An interrupted or partial write does not increment BytesSent until the entire request succeeds. A write that times out may already have transmitted a prefix.

## Python API mapping

| Gurux.Serial.Python | Gurux.Serial.Pascal |
| --- | --- |
| GXSerial(port, baud_rate, data_bits, parity, stop_bits) | TGXSerial.Create(PortName, Rate, Bits, ParityMode, Stops) |
| driver_factory | Optional Factory argument returning a fresh IGXSerialDriver for each session |
| port, port_name | Port, PortName |
| baud_rate, data_bits, parity, stop_bits | BaudRate, DataBits, Parity, StopBits |
| handshake, dtr_enable, rts_enable | Handshake, DtrEnable, RtsEnable |
| get_port_names, get_available_baud_rates | GetPortNames, GetAvailableBaudRates |
| is_port_available_async | IsPortAvailableAsync, also IsPortAvailable for a blocking probe |
| set_break_state | SetBreakState |
| get_bytes_to_read, get_bytes_to_write | BytesToRead, BytesToWrite or their Get methods |
| get_cd_holding, get_cts_holding, get_dsr_holding | CDHolding, CtsHolding, DsrHolding or their Get methods |
| receive_delay, async_wait_time | ReceiveDelay, AsyncWaitTime, stored for compatibility |
| settings, json_settings, copy | Settings, JsonSettings, Copy |
| get_validation_errors, validate | GetValidationErrors, Validate |
| get_synchronous, begin_synchronous, as_async | GetSynchronous, BeginSynchronous, AsAsync |

There was no earlier Pascal API to deprecate. Python-specific module aliases and keyword decorators do not apply. Use the Pascal types from Gurux.Common.Types. BaudRate accepts integer rates including values outside TBaudRate. GetAvailableBaudRates lists common rates, and the OS driver determines which rates and formats work.

### Settings compatibility

Set Settings or JsonSettings only while closed. XML uses Port, Bps and ByteSize. JSON uses PortName, BaudRate and DataBits. Both serialize StopBits as 1 for one stop bit, 2 for two and 3 for one and a half. Legacy Python fields without Bps, ByteSize, PortName, Handshake, DtrEnable and RtsEnable select the older zero-based StopBits representation. XML can contain sibling fields or a Serial wrapper. Empty input restores defaults.

### Native drivers

- Windows uses exclusive COM handles, overlapped I/O, a close event and cancellation completion before freeing each I/O buffer. Pending writes time out after one second.
- Linux uses nonblocking termios descriptors, TIOCEXCL and poll with a wake pipe. A blocked write waits up to one second for readiness. Linux maps the non-single stop-bit options to CSTOPB. Pseudo-terminals may lack modem lines. Unsupported modem input queries report the native error.
- The factory owner must outlive the media. A custom driver must interrupt outstanding reads and writes on Close. Calls hold interface references so the driver can release its handle on final destruction.

## Verification

Run the following commands from Development. The default tests use an injected driver, enumerate ports without opening them and exercise line changes, error propagation, cancellation, fragmented input and partial writes. The optional pair tests open both specified ports and transmit binary test data. Use a dedicated connected virtual pair.

```powershell
./Tests/Run-Tests.ps1 -TargetCPU x86_64
./Tests/Run-Tests.ps1 -TargetCPU i386
./Tests/Run-Tests.ps1 -TargetCPU x86_64 -Repeat 10 -First COM25 -Second COM26 -PythonGXCom C:/Projects/Python/GXCom
./Tests/Run-Tests.ps1 -TargetCPU i386 -Repeat 10 -First COM25 -Second COM26 -PythonGXCom C:/Projects/Python/GXCom
```

For the COM25/COM26 setup, run the Gurux Communication Bridge route between the two virtual ports first. The optional Python test loads Gurux.Common.Python and GXMedias/Gurux.Serial.Python from the given directory. It passes both JSON and XML to EchoClient and checks every byte value in both directions. From a configured Delphi environment, run `./Tests/Run-Tests.ps1 -Compiler dcc64.exe`.

Linux needs Python 3 and Free Pascal. The test helper creates two isolated pseudo-terminals and relays their traffic. It does not open a physical serial port.

```sh
REPEAT=10 sh Tests/run-linux.sh
```

## License

GPL-2.0-only or a separate commercial license from Gurux Ltd. See LICENSE and LICENSES/LicenseRef-Gurux-Commercial.

## Publishing

Configure the secrets below before pushing to the default branch `main`.
Every push to main runs the release workflow. The first release is `1.0.0`.
Each push produces at most one release. The highest applicable change
among unreleased non-merge commits determines the version.

- `BREAKING CHANGE:` or `feat!:` increments the major version.
- `feat:` increments the minor version.
- `fix:` and other ordinary commits increment the patch version.
- `docs:` alone skips publication. Conventional scopes are supported.

Use **Actions → Publish Boss and PubPascal** on the default branch for manual
releases. Enter a higher stable version without v or leave it blank for
automatic selection. Allow GitHub Actions to create tags and releases.
After Windows tests pass, the workflow creates a versioned commit for
the Boss tag and GitHub Release. The branch keeps development placeholders.
Install with `boss install github.com/Gurux/Gurux.Serial.Pascal`.

Publish Gurux.Common.Pascal first. The workflow tests against its highest stable v tag and pins that exact version in both release manifests. Manual runs can select another published Common version.

For initial registration, restrict the GitHub environment `pubpascal` to
the default branch. Configure these environment secrets using the verified
PubPascal project settings and your confirmed publisher account.

- `PUBPASCAL_SUPABASE_URL` — project URL such as `https://<project-ref>.supabase.co` without a trailing slash
- `PUBPASCAL_SUPABASE_KEY` — publishable key or legacy anon key. Never use a service role key.
- `PUBPASCAL_EMAIL` and `PUBPASCAL_PASSWORD` — publisher email login

Automatic releases submit missing listings for approval. For manual
releases, enable `register_pubpascal` to allow first registration.
Every release records the version, source ZIP and release link for the
authenticated publisher. Existing versions are checked and never overwritten.
This uses Supabase Auth and the packages and package_versions REST tables.
It depends on PubPascal allowing direct Data API access and on its schema.
Portal form validation and curated tabs are separate. If submission fails,
check the dashboard and rerun only failed jobs. The Boss tag already exists.
