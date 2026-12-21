//
// Jornada-20K Minimal OEMIoControl
//

#include <windows.h>
#include <nkintr.h>
#include <ceddk.h>
#include <pkfuncs.h>
#include <iltiming.h>
#include <oemwake.h>

extern DWORD OEMFindFirstWakeSource(void);

const WCHAR HALPlatformStr[] = L"HITACHI SH3 PLATFORM";
const WCHAR HALOEMStr[]      = L"Jornada-20K";

// ILTIMING Globals (referenced by timer0.src)
BOOL  fIntrTime = FALSE;
WORD  wNumInterrupts = 0;
DWORD dwIsrTime1 = 0, dwIsrTime2 = 0;
DWORD dwSPC = 0;
DWORD dwIntrTimeCountdown = 0;
DWORD dwIntrTimeCountdownRef = 0;

ULONG OEMGetBusDataByOffset(
    IN BUS_DATA_TYPE BusDataType,
    IN ULONG BusNumber,
    IN ULONG SlotNumber,
    IN PVOID Buffer,
    IN ULONG Offset,
    IN ULONG Length)
{
    return 0;
}

ULONG OEMSetBusDataByOffset(
    IN BUS_DATA_TYPE BusDataType,
    IN ULONG BusNumber,
    IN ULONG SlotNumber,
    IN PVOID Buffer,
    IN ULONG Offset,
    IN ULONG Length)
{
    return 0;
}

BOOL OEMIoControl(
    DWORD dwIoControlCode,
    LPVOID lpInBuf,
    DWORD nInBufSize,
    LPVOID lpOutBuf,
    DWORD nOutBufSize,
    LPDWORD lpBytesReturned)
{
    static DWORD dwIoctlLogCount = 0;
    BOOL retval = FALSE;

    if (lpBytesReturned)
        *lpBytesReturned = 0;

    if (dwIoctlLogCount < 10)
    {
        dwIoctlLogCount++;
        NKDbgPrintfW(L"[OAL] OEMIoControl #%u code=0x%08X\r\n", dwIoctlLogCount, dwIoControlCode);
    }

    switch (dwIoControlCode)
    {
    case IOCTL_HAL_GET_DEVICE_INFO:
        if (lpInBuf && nInBufSize == sizeof(DWORD))
        {
            DWORD spi = *(DWORD *)lpInBuf;
            LPCWSTR src = NULL;
            DWORD cb = 0;

            if (spi == SPI_GETPLATFORMTYPE)
            {
                src = HALPlatformStr;
                cb = sizeof(HALPlatformStr);
            }
            else if (spi == SPI_GETOEMINFO)
            {
                src = HALOEMStr;
                cb = sizeof(HALOEMStr);
            }

            if (src)
            {
                if (lpBytesReturned)
                    *lpBytesReturned = cb;
                if (lpOutBuf && nOutBufSize >= cb)
                {
                    memcpy(lpOutBuf, src, cb);
                    retval = TRUE;
                }
                else
                {
                    SetLastError(ERROR_INSUFFICIENT_BUFFER);
                }
            }
        }
        break;

    case IOCTL_HAL_ENABLE_WAKE:
        if (lpInBuf && nInBufSize == sizeof(DWORD))
        {
            OEMSetWakeupSource(*(PDWORD)lpInBuf);
            retval = TRUE;
        }
        break;

    case IOCTL_HAL_DISABLE_WAKE:
        if (lpInBuf && nInBufSize == sizeof(DWORD))
        {
            OEMResetWakeupSource(*(PDWORD)lpInBuf);
            retval = TRUE;
        }
        break;

    case IOCTL_HAL_GET_WAKE_SOURCE:
        if (lpOutBuf && nOutBufSize >= sizeof(DWORD))
        {
            *(PDWORD)lpOutBuf = OEMFindFirstWakeSource();
            if (lpBytesReturned)
                *lpBytesReturned = sizeof(DWORD);
            retval = TRUE;
        }
        break;

    default:
        SetLastError(ERROR_NOT_SUPPORTED);
        break;
    }

    return retval;
}
