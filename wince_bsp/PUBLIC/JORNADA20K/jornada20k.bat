@if "%_ECHOON%" == "" @echo off
echo Configuring Jornada-20K Full Desktop OS (Explorer + XP Skin + WordPad + CMD + Solitaire + FreeCell + Calc + TaskMgr)...

set _DEPTREES=winceos dcom ie shellsdk shell wceshellfe wceappsfe

call %_PUBLICROOT%\common\oak\misc\clearsysgenvars.bat

set SYSGEN_STANDARDSHELL=1
set SYSGEN_XPSKIN=1
set SYSGEN_CURSOR=1
set SYSGEN_CONSOLE=1
set SYSGEN_CMD=1
set SYSGEN_TOOLHELP=1
set SYSGEN_PWORD=1
set SYSGEN_SOLITARE=1
set SYSGEN_FREECELL=1
set SYSGEN_FONTS_TAHOMA=1
set SYSGEN_FONTS_COUR_1_30=1
set SYSGEN_FSROMONLY=
set SYSGEN_FSRAMROM=1
set SYSGEN_FSREGHIVE=1
set SYSGEN_FSREGRAM=
set SYSGEN_FATFS=1
set SYSGEN_STOREMGR=1
set SYSGEN_MSPART=1
