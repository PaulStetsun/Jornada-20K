param(
    [string]$BibPath = "E:\WINCE420\PUBLIC\JORNADA20K\RelDir\JORNADA20K_SH3Release\ce.bib"
)

# Non-core modules to compress in ROM (C flag) while keeping nk.exe, coredll.dll,
# filesys.exe, gwes.exe, ddi_flat.dll, device.exe, explorer.exe, ceshell.dll, commctrl.dll XIP
$compressModules = @(
    "pword.exe", "pwd_res.dll", "pwwiff.dll", "office.dll", "riched20.dll",
    "cplmain.cpl", "intll.cpl", "control.exe", "ctlpnl.exe",
    "solitare.exe", "freecell.exe", "pegcards.dll", "hrts_dll.dll",
    "shdocvw.dll", "shlwapi.dll", "ole32.dll", "oleaut32.dll", "commdlg.dll",
    "cmd.exe", "console.dll",
    "tcpstk.dll", "ndis.dll", "afd.dll", "iphlpapi.dll", "ws2.dll",
    "cxport.dll", "winsock.dll", "ws2instl.dll", "wspm.dll", "nspm.dll", "netui.dll",
    "fatutil.dll"
) | ForEach-Object { $_.ToLower() }

$lines = Get-Content $BibPath
$sec = ""
$modCompressed = 0
$ttfCompressed = 0

$out = foreach ($line in $lines) {
    if ($line -match '^\s*(MODULES|FILES)\s*$') {
        $sec = $matches[1]
        $line
        continue
    }
    if ($sec -eq "FILES" -and $line -match '^(\s*\S+\.ttf\s+\S+\s+NK\s+)(\S+)(.*)$') {
        $prefix = $matches[1]
        $flags = $matches[2]
        $suffix = $matches[3]
        if ($flags -match 'U') {
            $flags = $flags -replace 'U', ''
            $ttfCompressed++
            "$prefix$flags$suffix"
            continue
        }
    }
    if ($sec -eq "MODULES" -and $line -match '^(\s*)(\S+)(\s+\S+\s+NK)(\s*)(\S*)(.*)$') {
        $indent = $matches[1]
        $name = $matches[2]
        $mid = $matches[3]
        $sp = $matches[4]
        $flags = $matches[5]
        $suffix = $matches[6]
        if ($compressModules -contains $name.ToLower()) {
            if ($flags -notmatch 'C') {
                if ([string]::IsNullOrEmpty($flags)) {
                    $flags = "C"
                    $sp = "  "
                } else {
                    $flags = $flags + "C"
                }
                $modCompressed++
                "$indent$name$mid$sp$flags$suffix"
                continue
            }
        }
    }
    $line
}

[System.IO.File]::WriteAllLines($BibPath, $out)
Write-Host "compress_ce_bib: compressed $modCompressed modules (+C) and $ttfCompressed TTF fonts (-U)"
