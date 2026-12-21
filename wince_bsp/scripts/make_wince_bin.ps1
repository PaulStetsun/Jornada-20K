$nkNb0 = "E:\WINCE420\PUBLIC\JORNADA20K\RelDir\JORNADA20K_SH3Release\NK.nb0"
$outBin = "e:\wince\WINCE.BIN"

if (-not (Test-Path $nkNb0)) {
    Write-Error "NK.nb0 not found at $nkNb0"
    exit 1
}

# Build 4 KB (0x1000) SH-3 Little-Endian trampoline at 0xAC000000
$tramp = New-Object byte[] 0x1000

function Set-U16([byte[]]$buf, [int]$off, [uint16]$val) {
    $buf[$off]     = [byte]($val -band 0xFF)
    $buf[$off + 1] = [byte](($val -shr 8) -band 0xFF)
}

function Set-U32([byte[]]$buf, [int]$off, [int64]$val) {
    $u = [uint64]($val -band 0xFFFFFFFFL)
    $buf[$off]     = [byte]($u -band 0xFF)
    $buf[$off + 1] = [byte](($u -shr 8) -band 0xFF)
    $buf[$off + 2] = [byte](($u -shr 16) -band 0xFF)
    $buf[$off + 3] = [byte](($u -shr 24) -band 0xFF)
}

# 0x0000: bra 0x70; nop  (byte 0 MUST be 0x36 for Jornada-20K Boot ROM check!)
Set-U16 $tramp 0x0000 0xA036
Set-U16 $tramp 0x0002 0x0009

# 0x0070: Print "WCE\r\n" to HD64461 UART (0xB0008000 / LSR 0xB000800A) and jump to 0xAC001000
Set-U16 $tramp 0x0070 0xD108  # mov.l @(0x20,pc), r1 -> 0xB0008000
Set-U16 $tramp 0x0072 0xD209  # mov.l @(0x24,pc), r2 -> 0xB000800A
Set-U16 $tramp 0x0074 0xC70A  # mova  @(0x28,pc), r0 -> 0x00A0 ("WCE\r\n\0")
Set-U16 $tramp 0x0076 0x6303  # mov   r0, r3
Set-U16 $tramp 0x0078 0x6430  # loop: mov.b @r3, r4
Set-U16 $tramp 0x007A 0x2448  # tst   r4, r4
Set-U16 $tramp 0x007C 0x8906  # bt    done (0x008C)
Set-U16 $tramp 0x007E 0x6020  # wait_tx: mov.b @r2, r0
Set-U16 $tramp 0x0080 0xC820  # tst   #0x20, r0
Set-U16 $tramp 0x0082 0x89FC  # bt    wait_tx (0x007E)
Set-U16 $tramp 0x0084 0x2140  # mov.b r4, @r1
Set-U16 $tramp 0x0086 0x7301  # add   #1, r3
Set-U16 $tramp 0x0088 0xAFF6  # bra   loop (0x0078)
Set-U16 $tramp 0x008A 0x0009  # nop
Set-U16 $tramp 0x008C 0xD003  # done: mov.l @(0x0C,pc), r0 -> 0xAC001000
Set-U16 $tramp 0x008E 0x402B  # jmp   @r0
Set-U16 $tramp 0x0090 0x0009  # nop
Set-U16 $tramp 0x0092 0x0009  # nop

# Literal pool
Set-U32 $tramp 0x0094 0xB0008000  # HD64461 UART THR
Set-U32 $tramp 0x0098 0xB000800A  # HD64461 UART LSR
Set-U32 $tramp 0x009C 0xAC001000  # NK.nb0 entry (P2 uncached)

# String "WCE\r\n\0" at 0x00A0
$msg = [Text.Encoding]::ASCII.GetBytes("WCE`r`n`0")
[Array]::Copy($msg, 0, $tramp, 0x00A0, $msg.Length)

# Concatenate 4 KB trampoline + NK.nb0 -> WINCE.BIN
$nkBytes = [IO.File]::ReadAllBytes($nkNb0)
$outBytes = New-Object byte[] ($tramp.Length + $nkBytes.Length)
[Array]::Copy($tramp, 0, $outBytes, 0, $tramp.Length)
[Array]::Copy($nkBytes, 0, $outBytes, $tramp.Length, $nkBytes.Length)
[IO.File]::WriteAllBytes($outBin, $outBytes)

Write-Host ("Created {0}: {1} bytes ({2:N2} MB)" -f $outBin, $outBytes.Length, ($outBytes.Length / 1MB))
Write-Host ("  Byte[0..3]    = {0:X2} {1:X2} {2:X2} {3:X2} (expected 36 A0 09 00)" -f $outBytes[0], $outBytes[1], $outBytes[2], $outBytes[3])
Write-Host ("  Byte[0x1040..]= {0} (expected ECEC)" -f [Text.Encoding]::ASCII.GetString($outBytes, 0x1040, 4))
