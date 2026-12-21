#include <windows.h>

BOOL NLedDriverGetDeviceInfo(INT nInfoId, PVOID pOutput) { return FALSE; }
BOOL NLedDriverSetDevice(INT nInfoId, PVOID pInput) { return FALSE; }
VOID NLedDriverPowerDown(BOOL power_down) { (void)power_down; }
BOOL NLedDriverInitialize(VOID)
{
    RETAILMSG(1, (TEXT("[GWES] NLedDriverInitialize called!\r\n")));
    return TRUE;
}
