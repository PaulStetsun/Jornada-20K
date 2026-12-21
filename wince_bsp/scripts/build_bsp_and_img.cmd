@echo off
set _WINCEROOT=E:\WINCE420
set _HOSTCPUTYPE=i386
set WINCEDEBUG=retail
set IMGNOKITL=1
set IMGNODEBUGGER=1
set _FLATRELEASEDIR=E:\WINCE420\PUBLIC\JORNADA20K\RelDir\JORNADA20K_SH3Release

call E:\WINCE420\PUBLIC\COMMON\OAK\MISC\wince.bat SH3 JORNADA20K JORNADA20K
if errorlevel 1 exit /b 1

cd /d E:\WINCE420\PLATFORM\JORNADA20K
build -c
if errorlevel 1 exit /b 1

call buildrel
if errorlevel 1 exit /b 1

REM Run makeimg to generate ce.bib, reginit.ini, initobj.dat (initial uncompressed romimage may exceed tight ROMSIZE)
makeimg
if not exist "%_FLATRELEASEDIR%\ce.bib" exit /b 1

powershell -ExecutionPolicy Bypass -File e:\wince\compress_ce_bib.ps1 -BibPath "%_FLATRELEASEDIR%\ce.bib"
if errorlevel 1 exit /b 1

cd /d "%_FLATRELEASEDIR%"
romimage ce.bib
exit /b %ERRORLEVEL%
