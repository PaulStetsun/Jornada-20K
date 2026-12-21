//
// Jornada-20K USB Mouse & Keyboard Input Service (j20k_input.exe)
// Polls RP2040 FPGA registers at phys 0x14000010 (MOUSE_ABS) and 0x14000014 (KBD_FIFO)
// Uses PostKeybdMessage((HWND)-1, ...) so WM_CHAR works even with KbdNopUS.dll!
//

#include <windows.h>
#include <pkfuncs.h>
#include <keybd.h>

#define J20K_INPUT_PHYS_BASE    0x14000000UL
#define J20K_REG_MOUSE_ABS_IDX  (0x10 / 4)
#define J20K_REG_KBD_FIFO_IDX   (0x14 / 4)

#define SCREEN_MAX_X            639UL
#define SCREEN_MAX_Y            359UL

#ifndef MOUSEEVENTF_MIDDLEDOWN
#define MOUSEEVENTF_MIDDLEDOWN  0x0020
#endif
#ifndef MOUSEEVENTF_MIDDLEUP
#define MOUSEEVENTF_MIDDLEUP    0x0040
#endif

static void HidUsageToVkAndChar(BYTE usage, BOOL bShift, BOOL bCapsLock, BOOL bCtrl,
                                UINT *pVk, UINT *pChar)
{
    static const char s_numShift[10] = { '!', '@', '#', '$', '%', '^', '&', '*', '(', ')' };
    UINT vk = 0;
    UINT ch = 0;

    if (usage >= 0x04 && usage <= 0x1D)
    {
        UINT idx = (UINT)(usage - 0x04);
        vk = (UINT)('A' + idx);
        if (bCtrl)
            ch = 1 + idx;
        else if ((bShift && !bCapsLock) || (!bShift && bCapsLock))
            ch = (UINT)('A' + idx);
        else
            ch = (UINT)('a' + idx);
    }
    else if (usage >= 0x1E && usage <= 0x26)
    {
        UINT idx = (UINT)(usage - 0x1E);
        vk = (UINT)('1' + idx);
        ch = bShift ? (UINT)(BYTE)s_numShift[idx] : (UINT)('1' + idx);
    }
    else if (usage == 0x27)
    {
        vk = (UINT)'0';
        ch = bShift ? (UINT)(BYTE)s_numShift[9] : (UINT)'0';
    }
    else if (usage >= 0x3A && usage <= 0x45)
    {
        vk = (UINT)(VK_F1 + (usage - 0x3A));
        ch = 0;
    }
    else
    {
        switch (usage)
        {
        case 0x28: vk = VK_RETURN; ch = L'\r'; break;
        case 0x29: vk = VK_ESCAPE; ch = 0;     break;
        case 0x2A: vk = VK_BACK;   ch = L'\b'; break;
        case 0x2B: vk = VK_TAB;    ch = L'\t'; break;
        case 0x2C: vk = VK_SPACE;  ch = L' ';  break;

        // US QWERTY punctuation
        case 0x2D: vk = 0xBD; ch = bShift ? L'_' : L'-';  break;
        case 0x2E: vk = 0xBB; ch = bShift ? L'+' : L'=';  break;
        case 0x2F: vk = 0xDB; ch = bShift ? L'{' : L'[';  break;
        case 0x30: vk = 0xDD; ch = bShift ? L'}' : L']';  break;
        case 0x31: vk = 0xDC; ch = bShift ? L'|' : L'\\'; break;
        case 0x32: vk = 0xDC; ch = bShift ? L'~' : L'#';  break;
        case 0x33: vk = 0xBA; ch = bShift ? L':' : L';';  break;
        case 0x34: vk = 0xDE; ch = bShift ? L'"' : L'\''; break;
        case 0x35: vk = 0xC0; ch = bShift ? L'~' : L'`';  break;
        case 0x36: vk = 0xBC; ch = bShift ? L'<' : L',';  break;
        case 0x37: vk = 0xBE; ch = bShift ? L'>' : L'.';  break;
        case 0x38: vk = 0xBF; ch = bShift ? L'?' : L'/';  break;

        // Navigation & editing
        case 0x39: vk = VK_CAPITAL; ch = 0; break;
        case 0x49: vk = VK_INSERT;  ch = 0; break;
        case 0x4A: vk = VK_HOME;    ch = 0; break;
        case 0x4B: vk = VK_PRIOR;   ch = 0; break;
        case 0x4C: vk = VK_DELETE;  ch = 0; break;
        case 0x4D: vk = VK_END;     ch = 0; break;
        case 0x4E: vk = VK_NEXT;    ch = 0; break;
        case 0x4F: vk = VK_RIGHT;   ch = 0; break;
        case 0x50: vk = VK_LEFT;    ch = 0; break;
        case 0x51: vk = VK_DOWN;    ch = 0; break;
        case 0x52: vk = VK_UP;      ch = 0; break;

        // Modifiers (7-bit HID 0xE0..0xE6 -> 0x60..0x66, plus 0x68/0x6C alt shift mapping)
        case 0x60: vk = VK_CONTROL; ch = 0; break; // LCtrl
        case 0x61: vk = VK_SHIFT;   ch = 0; break; // LShift (0xE1 & 0x7F)
        case 0x62: vk = VK_MENU;    ch = 0; break; // LAlt
        case 0x64: vk = VK_CONTROL; ch = 0; break; // RCtrl
        case 0x65: vk = VK_SHIFT;   ch = 0; break; // RShift (0xE5 & 0x7F)
        case 0x66: vk = VK_MENU;    ch = 0; break; // RAlt
        case 0x68: vk = VK_SHIFT;   ch = 0; break; // Alt LShift mapping
        case 0x6C: vk = VK_SHIFT;   ch = 0; break; // Alt RShift mapping

        default:   vk = 0; ch = 0; break;
        }
    }

    *pVk = vk;
    *pChar = ch;
}

int WINAPI WinMain(
    HINSTANCE hInstance,
    HINSTANCE hPrevInstance,
    LPWSTR lpCmdLine,
    int nCmdShow)
{
    volatile DWORD *pReg;
    LPVOID pBase;
    DWORD prevX = 0xFFFFFFFFUL;
    DWORD prevY = 0xFFFFFFFFUL;
    DWORD prevBtn = 0;
    BOOL bLShift = FALSE;
    BOOL bRShift = FALSE;
    BOOL bLCtrl = FALSE;
    BOOL bRCtrl = FALSE;
    BOOL bLAlt = FALSE;
    BOOL bRAlt = FALSE;
    BOOL bCapsLock = FALSE;
    int kbdDbgCount = 0;

    (void)hInstance;
    (void)hPrevInstance;
    (void)nCmdShow;

    if (lpCmdLine && lpCmdLine[0] != 0)
    {
        SignalStarted(_wtol(lpCmdLine));
    }

    pBase = VirtualAlloc(NULL, 4096, MEM_RESERVE, PAGE_NOACCESS);
    if (!pBase)
    {
        RETAILMSG(1, (TEXT("[J20K_INPUT] VirtualAlloc failed!\r\n")));
        return 1;
    }

    if (!VirtualCopy(pBase, (LPVOID)(J20K_INPUT_PHYS_BASE >> 8), 4096,
                     PAGE_READWRITE | PAGE_NOCACHE | PAGE_PHYSICAL))
    {
        RETAILMSG(1, (TEXT("[J20K_INPUT] VirtualCopy failed!\r\n")));
        VirtualFree(pBase, 0, MEM_RELEASE);
        return 1;
    }

    pReg = (volatile DWORD *)pBase;
    RETAILMSG(1, (TEXT("[J20K_INPUT] Ready (phys 0x14000000 -> virt 0x%08X)\r\n"), pBase));

    for (;;)
    {
        DWORD mval = pReg[J20K_REG_MOUSE_ABS_IDX];
        DWORD x = mval & 0x3FFUL;
        DWORD y = (mval >> 16) & 0x1FFUL;
        DWORD btn = (mval >> 25) & 0x07UL;
        DWORD flags = 0;
        int count;

        if (x > SCREEN_MAX_X) x = SCREEN_MAX_X;
        if (y > SCREEN_MAX_Y) y = SCREEN_MAX_Y;

        if (x != prevX || y != prevY)
            flags |= MOUSEEVENTF_MOVE;

        if ((btn & 1UL) != (prevBtn & 1UL))
            flags |= (btn & 1UL) ? MOUSEEVENTF_LEFTDOWN : MOUSEEVENTF_LEFTUP;

        if ((btn & 2UL) != (prevBtn & 2UL))
            flags |= (btn & 2UL) ? MOUSEEVENTF_RIGHTDOWN : MOUSEEVENTF_RIGHTUP;

        if ((btn & 4UL) != (prevBtn & 4UL))
            flags |= (btn & 4UL) ? MOUSEEVENTF_MIDDLEDOWN : MOUSEEVENTF_MIDDLEUP;

        if (flags != 0)
        {
            DWORD absX = (x * 65535UL) / SCREEN_MAX_X;
            DWORD absY = (y * 65535UL) / SCREEN_MAX_Y;
            mouse_event(flags | MOUSEEVENTF_ABSOLUTE, absX, absY, 0, 0);
            prevX = x;
            prevY = y;
            prevBtn = btn;
        }

        for (count = 0; count < 64; count++)
        {
            DWORD k = pReg[J20K_REG_KBD_FIFO_IDX];
            BYTE usage;
            BOOL isBreak;
            BOOL bShift, bCtrl, bAlt;
            UINT vk = 0;
            UINT uChar = 0;
            UINT stateFlags = 0;
            UINT charState = 0;

            if ((k & 0x100UL) == 0)
                break;

            usage = (BYTE)(k & 0x7FUL);
            isBreak = ((k & 0x80UL) != 0);

            // Track modifier states (support 0x61/0x65 and 0x68/0x6C for Shift)
            if (usage == 0x61 || usage == 0x68) bLShift = !isBreak;
            else if (usage == 0x65 || usage == 0x6C) bRShift = !isBreak;
            else if (usage == 0x60) bLCtrl = !isBreak;
            else if (usage == 0x64) bRCtrl = !isBreak;
            else if (usage == 0x62) bLAlt = !isBreak;
            else if (usage == 0x66) bRAlt = !isBreak;
            else if (usage == 0x39 && !isBreak) bCapsLock = !bCapsLock;

            bShift = (bLShift || bRShift);
            bCtrl  = (bLCtrl  || bRCtrl);
            bAlt   = (bLAlt   || bRAlt);

            HidUsageToVkAndChar(usage, bShift, bCapsLock, bCtrl, &vk, &uChar);

            if (kbdDbgCount < 5)
            {
                kbdDbgCount++;
                NKDbgPrintfW(L"[J20K_INPUT] KBD raw=0x%02X vk=0x%02X ch=0x%02X\r\n",
                             (DWORD)(k & 0xFFUL), (DWORD)vk, (DWORD)uChar);
            }

            if (vk != 0)
            {
                stateFlags = isBreak ? 0 : KeyStateDownFlag;
                if (bShift)    stateFlags |= KeyShiftAnyShiftFlag;
                if (bCtrl)     stateFlags |= KeyShiftAnyCtrlFlag;
                if (bAlt)      stateFlags |= KeyShiftAnyAltFlag;
                if (bCapsLock) stateFlags |= KeyShiftCapitalFlag;

                if (isBreak || uChar == 0)
                {
                    PostKeybdMessage((HWND)-1, vk, stateFlags, 0, NULL, NULL);
                }
                else
                {
                    charState = stateFlags;
                    PostKeybdMessage((HWND)-1, vk, stateFlags, 1, &charState, &uChar);
                }
            }
        }

        Sleep(16);
    }

    return 0;
}
