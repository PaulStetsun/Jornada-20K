//
// Jornada-20K Native Win32 Task Manager & Memory Monitor (taskmgr.exe)
//

#include <windows.h>
#include <tlhelp32.h>

#define ID_LIST     101
#define ID_MEMLBL   102
#define ID_REFRESH  103
#define ID_ENDTASK  104
#define ID_TIMER    1

#define MAX_PROCS   64

static HWND  g_hList   = NULL;
static HWND  g_hMemLbl = NULL;
static DWORD g_pids[MAX_PROCS];
static int   g_procCount = 0;

static void RefreshTasks(void)
{
    HANDLE hSnap;
    PROCESSENTRY32 pe;
    MEMORYSTATUS ms;
    WCHAR line[128];
    int sel;

    if (!g_hList || !g_hMemLbl)
        return;

    sel = (int)SendMessage(g_hList, LB_GETCURSEL, 0, 0);
    SendMessage(g_hList, LB_RESETCONTENT, 0, 0);
    g_procCount = 0;

    hSnap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (hSnap != INVALID_HANDLE_VALUE)
    {
        pe.dwSize = sizeof(pe);
        if (Process32First(hSnap, &pe))
        {
            do
            {
                if (g_procCount < MAX_PROCS)
                {
                    g_pids[g_procCount++] = pe.th32ProcessID;
                    wsprintf(line, L"%-18s  PID:%08X  Thr:%u",
                             pe.szExeFile, pe.th32ProcessID, pe.cntThreads);
                    SendMessage(g_hList, LB_ADDSTRING, 0, (LPARAM)line);
                }
            } while (Process32Next(hSnap, &pe));
        }
        CloseToolhelp32Snapshot(hSnap);
    }

    if (sel >= 0 && sel < g_procCount)
        SendMessage(g_hList, LB_SETCURSEL, (WPARAM)sel, 0);

    ms.dwLength = sizeof(ms);
    GlobalMemoryStatus(&ms);
    wsprintf(line, L"RAM: %u KB free / %u KB total (%u%% used) | Procs: %d",
             ms.dwAvailPhys / 1024, ms.dwTotalPhys / 1024, ms.dwMemoryLoad, g_procCount);
    SetWindowText(g_hMemLbl, line);
}

static void EndSelectedTask(HWND hwnd)
{
    int sel = (int)SendMessage(g_hList, LB_GETCURSEL, 0, 0);
    HANDLE hProc;

    if (sel < 0 || sel >= g_procCount)
        return;

    if (g_pids[sel] == GetCurrentProcessId())
    {
        PostQuitMessage(0);
        return;
    }

    hProc = OpenProcess(0, FALSE, g_pids[sel]);
    if (hProc)
    {
        TerminateProcess(hProc, 0);
        CloseHandle(hProc);
        Sleep(100);
        RefreshTasks();
    }
    else
    {
        MessageBox(hwnd, L"Cannot terminate selected process.", L"Task Manager", MB_OK | MB_ICONEXCLAMATION);
    }
}

static LRESULT CALLBACK TaskMgrWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam)
{
    switch (msg)
    {
    case WM_CREATE:
        g_hMemLbl = CreateWindow(L"STATIC", L"Loading...",
            WS_CHILD | WS_VISIBLE | SS_LEFT,
            8, 8, 364, 20, hwnd, (HMENU)ID_MEMLBL, NULL, NULL);

        g_hList = CreateWindow(L"LISTBOX", NULL,
            WS_CHILD | WS_VISIBLE | WS_BORDER | WS_VSCROLL | LBS_NOTIFY,
            8, 32, 364, 180, hwnd, (HMENU)ID_LIST, NULL, NULL);

        CreateWindow(L"BUTTON", L"Refresh",
            WS_CHILD | WS_VISIBLE | BS_PUSHBUTTON,
            8, 220, 90, 28, hwnd, (HMENU)ID_REFRESH, NULL, NULL);

        CreateWindow(L"BUTTON", L"End Task",
            WS_CHILD | WS_VISIBLE | BS_PUSHBUTTON,
            282, 220, 90, 28, hwnd, (HMENU)ID_ENDTASK, NULL, NULL);

        RefreshTasks();
        SetTimer(hwnd, ID_TIMER, 2000, NULL);
        return 0;

    case WM_TIMER:
        if (wParam == ID_TIMER)
            RefreshTasks();
        return 0;

    case WM_COMMAND:
        if (LOWORD(wParam) == ID_REFRESH)
            RefreshTasks();
        else if (LOWORD(wParam) == ID_ENDTASK)
            EndSelectedTask(hwnd);
        return 0;

    case WM_DESTROY:
        KillTimer(hwnd, ID_TIMER);
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProc(hwnd, msg, wParam, lParam);
}

int WINAPI WinMain(HINSTANCE hInst, HINSTANCE hPrev, LPWSTR lpCmdLine, int nCmdShow)
{
    WNDCLASS wc;
    HWND hwnd;
    MSG msg;

    (void)hPrev;
    (void)lpCmdLine;

    memset(&wc, 0, sizeof(wc));
    wc.lpfnWndProc   = TaskMgrWndProc;
    wc.hInstance     = hInst;
    wc.hbrBackground = (HBRUSH)(COLOR_BTNFACE + 1);
    wc.lpszClassName = L"J20KTaskMgrClass";
    RegisterClass(&wc);

    hwnd = CreateWindow(L"J20KTaskMgrClass", L"Task Manager",
        WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX,
        110, 24, 388, 286, NULL, NULL, hInst, NULL);
    if (!hwnd)
        return 1;

    ShowWindow(hwnd, nCmdShow);
    UpdateWindow(hwnd);

    while (GetMessage(&msg, NULL, 0, 0))
    {
        TranslateMessage(&msg);
        DispatchMessage(&msg);
    }
    return (int)msg.wParam;
}
