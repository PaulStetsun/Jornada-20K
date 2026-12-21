@echo off
echo Flashing Jornada-20K (SH-3 Windows CE 4.20 SoC) to Tang Nano 20K External SPI Flash...
"C:\Gowin\Gowin_V1.9.11.03_Education_x64\Programmer\bin\programmer_cli.exe" --device GW2AR-18C --run 8 --fsFile "%~dp0impl\pnr\Jornada_20K.fs"
pause
