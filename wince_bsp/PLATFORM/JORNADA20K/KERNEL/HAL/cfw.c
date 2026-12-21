//
// Jornada-20K (SH7709S + HD64461 on Tang Nano 20K) OAL Core
//

#include <windows.h>
#include <bldver.h>
#include <nkintr.h>
#include <ceddk.h>
#include <memory.h>
#include <oemwake.h>

#include "shx.h"
#include "timer.h"

extern DWORD curridlehigh, curridlelow;
extern DWORD idleconv;
extern void NKForceCleanBoot(void);

#ifdef AddrCurMSec
static volatile DWORD * pCurMSec = (volatile DWORD *) AddrCurMSec;
#else
extern volatile DWORD CurMSec;
static volatile DWORD * pCurMSec = &CurMSec;
#endif
extern DWORD dwReschedTime;

extern BOOL fIntrTime;
extern BOOL bProfileTimerRunning;

volatile ULARGE_INTEGER CurTicks = { 0, 0 };
volatile ULARGE_INTEGER * pCurTicks = &CurTicks;

extern DWORD dwReschedIncrement;
extern DWORD OEMCount1ms;

unsigned long OEMClockFreq = OEM_CLOCK_FREQ;

extern void InitClock(void);
extern void CPUEnterIdle(DWORD);
extern DWORD CPUGetSysTimerCountElapsed(
    DWORD dwTimerCountdownMSec,
    volatile DWORD *pCurMSec,
    DWORD *pPartialCurMSec,
    volatile ULARGE_INTEGER *pCurTicks
);
extern DWORD CPUGetSysTimerCountMax(DWORD dwIdleMSecRequested);
extern void CPUSetSysTimerCount(DWORD dwCountdownMSec);
extern BOOL CPUClearSysTimerIRQ(void);
extern DWORD PerfCountSinceTick(void);
extern DWORD PerfCountFreq(void);

// HD64461 register pointers (P2 uncached)
#define HD64461_LCDCBAR     ((volatile USHORT *)0xB0001000)
#define HD64461_LCDCLOR     ((volatile USHORT *)0xB0001002)
#define HD64461_LCDCCR      ((volatile USHORT *)0xB0001004)
#define HD64461_LDR3        ((volatile USHORT *)0xB000101E)
#define HD64461_NIRR        ((volatile USHORT *)0xB0005000)
#define HD64461_NIMR        ((volatile USHORT *)0xB0005002)

//------------------------------------------------------------------------------
// OEMInit - Initialize Jornada-20K hardware interfaces
//------------------------------------------------------------------------------
void OEMInit(void)
{
    OEMWriteDebugString(L"\r\nJornada-20K WinCE 4.20 OEMInit\r\n");

    // Configure HD64461 LCDC for 640x360 16bpp RGB565
    // Enable FPGA hardware cursor (bit 15 = 1) since ddi_flat.cpp does not draw a SW cursor, Display ON (bit 0 = 1)
    *HD64461_LCDCBAR = 0x0000;
    *HD64461_LCDCLOR = 1280;    // 640 * 2 bytes/pixel
    *HD64461_LDR3    = 0x0008;  // 16bpp RGB565
    *HD64461_LCDCCR  = 0x8001;  // Display ON, FPGA HW cursor ON

    // Fill only top 8 rows (4px white + 4px blue) to verify 16bpp RGB565 without slow full-screen fill
    {
        volatile USHORT *vram = (volatile USHORT *)0xB2000000;
        DWORD i;
        for (i = 0; i < 640 * 4; i++)
            vram[i] = 0xFFFF;
        for (; i < 640 * 8; i++)
            vram[i] = 0x0015;
    }

    // Mask and clear all HD64461 interrupts
    *HD64461_NIMR = 0xFFFF;
    *HD64461_NIRR = 0xFFFF;

    // Set IRL independent mode on SH7709S INTC
    *(volatile USHORT *)SH3_INTC_ICR1 = *(volatile USHORT *)SH3_INTC_ICR1 & ~INTC_ICR1_IRL;

    // Clear any pending SH7709S IRQ0..IRQ5
    *(volatile BYTE *)SH3_INTC_IRR0 = 0x00;

    // Initialize system tick timer (TMU0, 1 ms @ PCLOCK/4 = 1.0125 MHz)
    idleconv = 1;
    OEMClockFreq = OEM_CLOCK_FREQ;
    InitClock();

    OEMPowerManagerInit();
    OEMSetWakeupSource(SYSINTR_RTC_ALARM);

    OEMWriteDebugString(L"Jornada-20K OEMInit done.\r\n");
}

//------------------------------------------------------------------------------
// OEMInterruptEnable
//------------------------------------------------------------------------------
BOOL OEMInterruptEnable(DWORD idInt, LPVOID pvData, DWORD cbData)
{
    switch (idInt)
    {
    case SYSINTR_BREAK:
    case SYSINTR_RTC_ALARM:
    case SYSINTR_TIMING:
        return TRUE;
    default:
        return FALSE;
    }
}

//------------------------------------------------------------------------------
// OEMInterruptDisable
//------------------------------------------------------------------------------
void OEMInterruptDisable(DWORD idInt)
{
    (void)idInt;
}

//------------------------------------------------------------------------------
// OEMInterruptDone
//------------------------------------------------------------------------------
void OEMInterruptDone(DWORD idInt)
{
    (void)idInt;
}

//------------------------------------------------------------------------------
// High-resolution performance counter
//------------------------------------------------------------------------------
BOOL OEMQueryPerformanceCounter(LARGE_INTEGER *lpliPerformanceCount)
{
    ULARGE_INTEGER liBase;
    DWORD dwCurCount;

    do {
        liBase = CurTicks;
        dwCurCount = PerfCountSinceTick();
    } while (liBase.LowPart != CurTicks.LowPart);

    lpliPerformanceCount->QuadPart = liBase.QuadPart + dwCurCount;
    return TRUE;
}

BOOL OEMQueryPerformanceFrequency(LARGE_INTEGER *lpliPerformanceFreq)
{
    lpliPerformanceFreq->QuadPart = PerfCountFreq();
    return TRUE;
}

//------------------------------------------------------------------------------
// OEMIdle
//------------------------------------------------------------------------------
static DWORD dwPartialCurMSec = 0;

void OEMIdle(DWORD dwIdleParam)
{
    DWORD dwIdleMSec;
    DWORD dwPrevMSec = *pCurMSec;
    ULARGE_INTEGER currIdle;

    currIdle.LowPart = curridlelow;
    currIdle.HighPart = curridlehigh;

    if ((int)(dwIdleMSec = dwReschedTime - dwPrevMSec) <= 0)
        return;

    // Simple idle until next 1ms TMU0 tick (safe on FPGA SH7709S)
    CPUEnterIdle(dwIdleParam);

    currIdle.QuadPart += RESCHED_PERIOD;
    curridlelow = currIdle.LowPart;
    curridlehigh = currIdle.HighPart;
}

//------------------------------------------------------------------------------
// SC_GetTickCount
//------------------------------------------------------------------------------
DWORD SC_GetTickCount(void)
{
    DWORD dwInc = 0, dwPartial = dwPartialCurMSec;
    ULARGE_INTEGER cdummy = {0, 0};
    DWORD curReturnMSec = *pCurMSec;
    CPUGetSysTimerCountElapsed(RESCHED_PERIOD, &dwInc, &dwPartial, &cdummy);
    return (curReturnMSec == *pCurMSec) ? curReturnMSec + dwInc : *pCurMSec;
}

//------------------------------------------------------------------------------
// OEMGetExtensionDRAM
//------------------------------------------------------------------------------
BOOL OEMGetExtensionDRAM(LPDWORD lpMemStart, LPDWORD lpMemLen)
{
    return FALSE;
}

//------------------------------------------------------------------------------
// Stubs for unused parallel debug port
//------------------------------------------------------------------------------
int NoPPFS = 1;
int OEMParallelPortInit(void) { return FALSE; }
int OEMParallelPortGetByte(void) { return -1; }
VOID OEMParallelPortSendByte(BYTE chData) { (void)chData; }
