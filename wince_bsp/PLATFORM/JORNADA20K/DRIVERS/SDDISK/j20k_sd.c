//
// Jornada-20K MicroSD SPI Block Driver (j20k_sd.dll -> DSK1: -> \Storage Card\)
// FPGA SPI registers at phys 0x14000000:
//   offset 0x00 (SD_DATA, 32-bit R/W): write [7:0] starts SPI Mode 0 xfer, read [7:0] returns RX byte
//   offset 0x04 (SD_CTRL, 32-bit R/W): bit 0 = CS_N (1=deselect, 0=select), bit 1 = FAST_CLK, bit 7 (RO) = BUSY
//

#include <windows.h>
#include <pkfuncs.h>
#include <diskio.h>
#include <storemgr.h>

#define SD_PHYS_BASE        0x14000000UL
#define SD_REG_DATA_IDX     0   // offset 0x00
#define SD_REG_CTRL_IDX     1   // offset 0x04

#define SD_CTRL_CS_N        0x01UL
#define SD_CTRL_FAST_CLK    0x02UL
#define SD_CTRL_BUSY        0x80UL

#define SD_SECTOR_SIZE      512UL
#define SD_FALLBACK_SECTORS 262144UL // 128 MB fallback if CSD fails

typedef struct _SD_CONTEXT {
    volatile DWORD   *pReg;
    CRITICAL_SECTION  cs;
    BOOL              bCardReady;
    BOOL              bSdhc;
    BOOL              bFastClk;
    DWORD             dwTotalSectors;
} SD_CONTEXT, *PSD_CONTEXT;

static SD_CONTEXT g_sd;

static void SdWaitReady(PSD_CONTEXT pCtx)
{
    DWORD timeout = 100000;
    while ((pCtx->pReg[SD_REG_CTRL_IDX] & SD_CTRL_BUSY) && --timeout)
    {
    }
}

static void SdSetCtrl(PSD_CONTEXT pCtx, BOOL bCsLow, BOOL bFastClk)
{
    DWORD val = (bCsLow ? 0UL : SD_CTRL_CS_N) | (bFastClk ? SD_CTRL_FAST_CLK : 0UL);
    SdWaitReady(pCtx);
    pCtx->pReg[SD_REG_CTRL_IDX] = val;
}

static BYTE SdXfer(PSD_CONTEXT pCtx, BYTE tx)
{
    SdWaitReady(pCtx);
    pCtx->pReg[SD_REG_DATA_IDX] = (DWORD)tx;
    SdWaitReady(pCtx);
    return (BYTE)(pCtx->pReg[SD_REG_DATA_IDX] & 0xFFUL);
}

static void SdSelect(PSD_CONTEXT pCtx)
{
    SdSetCtrl(pCtx, TRUE, pCtx->bFastClk);
    SdXfer(pCtx, 0xFF);
}

static void SdDeselect(PSD_CONTEXT pCtx)
{
    SdSetCtrl(pCtx, FALSE, pCtx->bFastClk);
    SdXfer(pCtx, 0xFF);
}

static BYTE SdSendCmd(PSD_CONTEXT pCtx, BYTE cmd, DWORD arg, BYTE crc)
{
    BYTE r = 0xFF;
    int i;

    if (cmd != 0)
    {
        for (i = 0; i < 64; i++)
        {
            if (SdXfer(pCtx, 0xFF) == 0xFF)
                break;
        }
    }

    SdXfer(pCtx, (BYTE)(0x40 | (cmd & 0x3F)));
    SdXfer(pCtx, (BYTE)((arg >> 24) & 0xFF));
    SdXfer(pCtx, (BYTE)((arg >> 16) & 0xFF));
    SdXfer(pCtx, (BYTE)((arg >> 8) & 0xFF));
    SdXfer(pCtx, (BYTE)(arg & 0xFF));
    SdXfer(pCtx, crc);

    for (i = 0; i < 16; i++)
    {
        r = SdXfer(pCtx, 0xFF);
        if ((r & 0x80) == 0)
            break;
    }

    return r;
}

static BOOL SdReadDataBlock(PSD_CONTEXT pCtx, BYTE *buf, DWORD len)
{
    DWORD timeout;
    BYTE tok = 0xFF;
    DWORD i;

    for (timeout = 0; timeout < 50000; timeout++)
    {
        tok = SdXfer(pCtx, 0xFF);
        if (tok == 0xFE)
            break;
        if (tok != 0xFF)
            return FALSE;
    }
    if (tok != 0xFE)
        return FALSE;

    for (i = 0; i < len; i++)
        buf[i] = SdXfer(pCtx, 0xFF);

    // Discard 2-byte CRC
    SdXfer(pCtx, 0xFF);
    SdXfer(pCtx, 0xFF);
    return TRUE;
}

static DWORD SdParseCsdSectors(const BYTE csd[16])
{
    BYTE csdStruct = (BYTE)((csd[0] >> 6) & 0x03);
    if (csdStruct == 1)
    {
        // CSD Version 2.0 (SDHC/SDXC)
        DWORD cSize = (((DWORD)(csd[7] & 0x3F)) << 16) |
                      (((DWORD)csd[8]) << 8) |
                      ((DWORD)csd[9]);
        if (cSize >= 0x1FFFFF)
            return 0x7FFFFC00UL; // Cap at ~1 TB for 32-bit DWORD
        return (cSize + 1UL) * 1024UL;
    }
    else if (csdStruct == 0)
    {
        // CSD Version 1.0 (SDSC)
        DWORD readBlLen = (DWORD)(csd[5] & 0x0F);
        DWORD cSize = (((DWORD)(csd[6] & 0x03)) << 10) |
                      (((DWORD)csd[7]) << 2) |
                      (((DWORD)csd[8] >> 6) & 0x03);
        DWORD cSizeMult = (((DWORD)(csd[9] & 0x03)) << 1) |
                          (((DWORD)csd[10] >> 7) & 0x01);
        DWORD shift = cSizeMult + 2 + readBlLen;
        if (shift >= 9)
            return (cSize + 1UL) << (shift - 9);
    }
    return 0;
}

static BOOL SdCardInit(PSD_CONTEXT pCtx)
{
    BYTE r;
    BYTE r7[4];
    BYTE ocr[4];
    BYTE csd[16];
    BOOL isV2 = FALSE;
    int tries;
    DWORD sectors = 0;

    pCtx->bFastClk = FALSE;
    pCtx->bSdhc = FALSE;
    pCtx->bCardReady = FALSE;

    // 80+ dummy clocks with CS_N=1, FAST_CLK=0 (200 kHz)
    SdSetCtrl(pCtx, FALSE, FALSE);
    for (tries = 0; tries < 12; tries++)
        SdXfer(pCtx, 0xFF);

    // CMD0: GO_IDLE_STATE
    r = 0xFF;
    for (tries = 0; tries < 10; tries++)
    {
        SdSelect(pCtx);
        r = SdSendCmd(pCtx, 0, 0, 0x95);
        SdDeselect(pCtx);
        if (r == 0x01)
            break;
        Sleep(2);
    }
    if (r != 0x01)
    {
        RETAILMSG(1, (TEXT("[J20K_SD] CMD0 failed (r=0x%02X)\r\n"), r));
        return FALSE;
    }

    // CMD8: SEND_IF_COND (0x000001AA)
    SdSelect(pCtx);
    r = SdSendCmd(pCtx, 8, 0x000001AAUL, 0x87);
    if (r == 0x01)
    {
        r7[0] = SdXfer(pCtx, 0xFF);
        r7[1] = SdXfer(pCtx, 0xFF);
        r7[2] = SdXfer(pCtx, 0xFF);
        r7[3] = SdXfer(pCtx, 0xFF);
        if ((r7[2] & 0x0F) == 0x01 && r7[3] == 0xAA)
            isV2 = TRUE;
    }
    SdDeselect(pCtx);

    // ACMD41 loop (CMD55 + ACMD41)
    r = 0xFF;
    for (tries = 0; tries < 1000; tries++)
    {
        SdSelect(pCtx);
        r = SdSendCmd(pCtx, 55, 0, 0x65);
        SdDeselect(pCtx);
        if (r > 0x01)
        {
            Sleep(1);
            continue;
        }

        SdSelect(pCtx);
        r = SdSendCmd(pCtx, 41, isV2 ? 0x40000000UL : 0x00000000UL, isV2 ? 0x77 : 0xE5);
        SdDeselect(pCtx);
        if (r == 0x00)
            break;
        Sleep(1);
    }
    if (r != 0x00)
    {
        RETAILMSG(1, (TEXT("[J20K_SD] ACMD41 timeout (r=0x%02X)\r\n"), r));
        return FALSE;
    }

    // CMD58: READ_OCR (check CCS bit 30)
    SdSelect(pCtx);
    r = SdSendCmd(pCtx, 58, 0, 0xFD);
    if (r == 0x00)
    {
        ocr[0] = SdXfer(pCtx, 0xFF);
        ocr[1] = SdXfer(pCtx, 0xFF);
        ocr[2] = SdXfer(pCtx, 0xFF);
        ocr[3] = SdXfer(pCtx, 0xFF);
        if (ocr[0] & 0x40)
            pCtx->bSdhc = TRUE;
    }
    SdDeselect(pCtx);

    // For SDSC, force 512-byte block length via CMD16
    if (!pCtx->bSdhc)
    {
        SdSelect(pCtx);
        SdSendCmd(pCtx, 16, SD_SECTOR_SIZE, 0x15);
        SdDeselect(pCtx);
    }

    // CMD9: SEND_CSD to calculate exact 512-byte sector count
    SdSelect(pCtx);
    r = SdSendCmd(pCtx, 9, 0, 0xAF);
    if (r == 0x00 && SdReadDataBlock(pCtx, csd, 16))
    {
        sectors = SdParseCsdSectors(csd);
    }
    SdDeselect(pCtx);

    if (sectors == 0)
        sectors = SD_FALLBACK_SECTORS;

    pCtx->dwTotalSectors = sectors;
    pCtx->bFastClk = TRUE;
    pCtx->bCardReady = TRUE;
    SdSetCtrl(pCtx, FALSE, TRUE);

    RETAILMSG(1, (TEXT("[J20K_SD] Ready sectors=%u sdhc=%u\r\n"),
              pCtx->dwTotalSectors, pCtx->bSdhc ? 1U : 0U));
    return TRUE;
}

static BOOL SdReadSector(PSD_CONTEXT pCtx, DWORD sector, BYTE *buf)
{
    DWORD addr = pCtx->bSdhc ? sector : (sector << 9);
    BYTE r;
    BOOL ok = FALSE;

    SdSelect(pCtx);
    r = SdSendCmd(pCtx, 17, addr, 0xFF);
    if (r == 0x00)
    {
        ok = SdReadDataBlock(pCtx, buf, SD_SECTOR_SIZE);
    }
    SdDeselect(pCtx);
    return ok;
}

static BOOL SdWriteSector(PSD_CONTEXT pCtx, DWORD sector, const BYTE *buf)
{
    DWORD addr = pCtx->bSdhc ? sector : (sector << 9);
    BYTE r;
    BYTE resp;
    DWORD i;
    DWORD timeout;
    BOOL ok = FALSE;

    SdSelect(pCtx);
    r = SdSendCmd(pCtx, 24, addr, 0xFF);
    if (r == 0x00)
    {
        // One dummy byte + start block token 0xFE
        SdXfer(pCtx, 0xFF);
        SdXfer(pCtx, 0xFE);

        // 512 data bytes
        for (i = 0; i < SD_SECTOR_SIZE; i++)
            SdXfer(pCtx, buf[i]);

        // 2 dummy CRC bytes
        SdXfer(pCtx, 0xFF);
        SdXfer(pCtx, 0xFF);

        // Check data response token (xxx00101 = 0x05 accepted)
        resp = SdXfer(pCtx, 0xFF);
        if ((resp & 0x1F) == 0x05)
        {
            // Wait while card is busy (MISO == 0x00)
            for (timeout = 0; timeout < 200000; timeout++)
            {
                if (SdXfer(pCtx, 0xFF) == 0xFF)
                {
                    ok = TRUE;
                    break;
                }
            }
        }
    }
    SdDeselect(pCtx);
    return ok;
}

static DWORD SdDoSgIo(PSD_CONTEXT pCtx, PSG_REQ pReq, BOOL bWrite)
{
    BYTE secBuf[SD_SECTOR_SIZE];
    DWORD curSec;
    DWORD secRem;
    DWORD sgIdx = 0;
    DWORD sgOff = 0;
    HANDLE hCaller;

    if (!pReq || pReq->sr_num_sg == 0)
        return ERROR_INVALID_PARAMETER;

    if (pReq->sr_start >= pCtx->dwTotalSectors ||
        pReq->sr_num_sec > (pCtx->dwTotalSectors - pReq->sr_start))
    {
        return ERROR_SECTOR_NOT_FOUND;
    }

    hCaller = GetCallerProcess();
    curSec = pReq->sr_start;
    secRem = pReq->sr_num_sec;

    EnterCriticalSection(&pCtx->cs);

    while (secRem > 0)
    {
        DWORD copied = 0;

        if (!bWrite)
        {
            if (!SdReadSector(pCtx, curSec, secBuf))
            {
                LeaveCriticalSection(&pCtx->cs);
                return ERROR_READ_FAULT;
            }
        }

        while (copied < SD_SECTOR_SIZE)
        {
            BYTE *pUserBuf;
            DWORD chunk;

            while (sgIdx < pReq->sr_num_sg && sgOff >= pReq->sr_sglist[sgIdx].sb_len)
            {
                sgIdx++;
                sgOff = 0;
            }
            if (sgIdx >= pReq->sr_num_sg)
            {
                LeaveCriticalSection(&pCtx->cs);
                return ERROR_INVALID_PARAMETER;
            }

            pUserBuf = (BYTE *)MapPtrToProcess(pReq->sr_sglist[sgIdx].sb_buf, hCaller);
            if (!pUserBuf)
            {
                LeaveCriticalSection(&pCtx->cs);
                return ERROR_INVALID_PARAMETER;
            }

            chunk = pReq->sr_sglist[sgIdx].sb_len - sgOff;
            if (chunk > (SD_SECTOR_SIZE - copied))
                chunk = SD_SECTOR_SIZE - copied;

            if (bWrite)
                memcpy(secBuf + copied, pUserBuf + sgOff, chunk);
            else
                memcpy(pUserBuf + sgOff, secBuf + copied, chunk);

            copied += chunk;
            sgOff += chunk;
        }

        if (bWrite)
        {
            if (!SdWriteSector(pCtx, curSec, secBuf))
            {
                LeaveCriticalSection(&pCtx->cs);
                return ERROR_WRITE_FAULT;
            }
        }

        curSec++;
        secRem--;
    }

    LeaveCriticalSection(&pCtx->cs);
    return ERROR_SUCCESS;
}

BOOL WINAPI DllMain(HANDLE hInstDll, DWORD dwReason, LPVOID lpvReserved)
{
    (void)hInstDll;
    (void)lpvReserved;
    if (dwReason == DLL_PROCESS_ATTACH)
    {
        DisableThreadLibraryCalls((HMODULE)hInstDll);
    }
    return TRUE;
}

DWORD DSK_Init(DWORD dwContext)
{
    LPVOID pBase;
    (void)dwContext;

    memset(&g_sd, 0, sizeof(g_sd));
    InitializeCriticalSection(&g_sd.cs);

    pBase = VirtualAlloc(NULL, 4096, MEM_RESERVE, PAGE_NOACCESS);
    if (!pBase)
    {
        DeleteCriticalSection(&g_sd.cs);
        return 0;
    }

    if (!VirtualCopy(pBase, (LPVOID)(SD_PHYS_BASE >> 8), 4096,
                     PAGE_READWRITE | PAGE_NOCACHE | PAGE_PHYSICAL))
    {
        VirtualFree(pBase, 0, MEM_RELEASE);
        DeleteCriticalSection(&g_sd.cs);
        return 0;
    }

    g_sd.pReg = (volatile DWORD *)pBase;

    EnterCriticalSection(&g_sd.cs);
    if (!SdCardInit(&g_sd))
    {
        LeaveCriticalSection(&g_sd.cs);
        VirtualFree(pBase, 0, MEM_RELEASE);
        g_sd.pReg = NULL;
        DeleteCriticalSection(&g_sd.cs);
        return 0;
    }
    LeaveCriticalSection(&g_sd.cs);

    return (DWORD)&g_sd;
}

BOOL DSK_Deinit(DWORD hDeviceContext)
{
    PSD_CONTEXT pCtx = (PSD_CONTEXT)hDeviceContext;
    if (pCtx && pCtx->pReg)
    {
        VirtualFree((LPVOID)pCtx->pReg, 0, MEM_RELEASE);
        pCtx->pReg = NULL;
        DeleteCriticalSection(&pCtx->cs);
    }
    return TRUE;
}

DWORD DSK_Open(DWORD hDeviceContext, DWORD AccessCode, DWORD ShareMode)
{
    (void)AccessCode;
    (void)ShareMode;
    return hDeviceContext;
}

BOOL DSK_Close(DWORD hOpenContext)
{
    (void)hOpenContext;
    return TRUE;
}

DWORD DSK_Read(DWORD hOpenContext, LPVOID pBuffer, DWORD Count)
{
    (void)hOpenContext;
    (void)pBuffer;
    (void)Count;
    return 0;
}

DWORD DSK_Write(DWORD hOpenContext, LPCVOID pBuffer, DWORD Count)
{
    (void)hOpenContext;
    (void)pBuffer;
    (void)Count;
    return 0;
}

DWORD DSK_Seek(DWORD hOpenContext, long Amount, WORD Type)
{
    (void)hOpenContext;
    (void)Amount;
    (void)Type;
    return (DWORD)-1;
}

void DSK_PowerUp(DWORD hDeviceContext)
{
    (void)hDeviceContext;
}

void DSK_PowerDown(DWORD hDeviceContext)
{
    (void)hDeviceContext;
}

BOOL DSK_IOControl(
    DWORD hOpenContext,
    DWORD dwCode,
    PBYTE pBufIn,
    DWORD dwLenIn,
    PBYTE pBufOut,
    DWORD dwLenOut,
    PDWORD pdwActualOut)
{
    PSD_CONTEXT pCtx = (PSD_CONTEXT)hOpenContext;
    DWORD status = ERROR_SUCCESS;

    if (!pCtx || !pCtx->bCardReady)
    {
        SetLastError(ERROR_NOT_READY);
        return FALSE;
    }

    if (pdwActualOut)
        *pdwActualOut = 0;

    switch (dwCode)
    {
    case IOCTL_DISK_GETINFO:
    case DISK_IOCTL_GETINFO:
    {
        PDISK_INFO pdi = (PDISK_INFO)(pBufOut ? pBufOut : pBufIn);
        DWORD len = pBufOut ? dwLenOut : dwLenIn;
        if (!pdi || len < sizeof(DISK_INFO))
        {
            status = ERROR_INSUFFICIENT_BUFFER;
            break;
        }
        pdi->di_total_sectors  = pCtx->dwTotalSectors;
        pdi->di_bytes_per_sect = SD_SECTOR_SIZE;
        pdi->di_heads          = 16;
        pdi->di_sectors        = 64;
        pdi->di_cylinders      = pCtx->dwTotalSectors / (16 * 64);
        if (pdi->di_cylinders == 0) pdi->di_cylinders = 1;
        pdi->di_flags          = DISK_INFO_FLAG_CHS_UNCERTAIN | DISK_INFO_FLAG_PAGEABLE;
        if (pdwActualOut)
            *pdwActualOut = sizeof(DISK_INFO);
        break;
    }

    case IOCTL_DISK_SETINFO:
    case DISK_IOCTL_SETINFO:
    case IOCTL_DISK_INITIALIZED:
    case DISK_IOCTL_INITIALIZED:
        break;

    case IOCTL_DISK_READ:
    case DISK_IOCTL_READ:
    {
        PSG_REQ pReq = (PSG_REQ)pBufIn;
        if (!pReq || dwLenIn < sizeof(SG_REQ))
        {
            status = ERROR_INVALID_PARAMETER;
            break;
        }
        status = SdDoSgIo(pCtx, pReq, FALSE);
        pReq->sr_status = status;
        break;
    }

    case IOCTL_DISK_WRITE:
    case DISK_IOCTL_WRITE:
    {
        PSG_REQ pReq = (PSG_REQ)pBufIn;
        if (!pReq || dwLenIn < sizeof(SG_REQ))
        {
            status = ERROR_INVALID_PARAMETER;
            break;
        }
        status = SdDoSgIo(pCtx, pReq, TRUE);
        pReq->sr_status = status;
        break;
    }

    case IOCTL_DISK_GETNAME:
    case DISK_IOCTL_GETNAME:
    {
        static const WCHAR szName[] = L"SDCard";
        if (!pBufOut || dwLenOut < sizeof(szName))
        {
            status = ERROR_INSUFFICIENT_BUFFER;
            break;
        }
        memcpy(pBufOut, szName, sizeof(szName));
        if (pdwActualOut)
            *pdwActualOut = sizeof(szName);
        break;
    }

    case IOCTL_DISK_DEVICE_INFO:
    {
        PSTORAGEDEVICEINFO psdi = (PSTORAGEDEVICEINFO)(pBufIn ? pBufIn : pBufOut);
        DWORD len = pBufIn ? dwLenIn : dwLenOut;
        if (!psdi || len < sizeof(STORAGEDEVICEINFO))
        {
            status = ERROR_INSUFFICIENT_BUFFER;
            break;
        }
        memset(psdi, 0, sizeof(STORAGEDEVICEINFO));
        psdi->cbSize        = sizeof(STORAGEDEVICEINFO);
        lstrcpy(psdi->szProfile, L"SDDisk");
        psdi->dwDeviceClass = STORAGE_DEVICE_CLASS_BLOCK;
        psdi->dwDeviceType  = STORAGE_DEVICE_TYPE_REMOVABLE_MEDIA;
        psdi->dwDeviceFlags = STORAGE_DEVICE_FLAG_READWRITE;
        if (pdwActualOut)
            *pdwActualOut = sizeof(STORAGEDEVICEINFO);
        break;
    }

    default:
        status = ERROR_NOT_SUPPORTED;
        break;
    }

    if (status != ERROR_SUCCESS)
    {
        SetLastError(status);
        return FALSE;
    }
    return TRUE;
}
