//
// Jornada-20K Native Win32 Calculator (calc.exe)
//

#include <windows.h>
#include <stdlib.h>

#define ID_DISPLAY  100
#define ID_BTN_BASE 200

static const WCHAR *g_btnLabels[20] = {
    L"C",   L"CE",  L"<-",  L"/",
    L"7",   L"8",   L"9",   L"*",
    L"4",   L"5",   L"6",   L"-",
    L"1",   L"2",   L"3",   L"+",
    L"+/-", L"0",   L".",   L"="
};

static HWND   g_hDisplay = NULL;
static double g_accum = 0.0;
static WCHAR  g_op = 0;
static BOOL   g_newEntry = TRUE;
static WCHAR  g_buf[64] = L"0";

static void UpdateDisplay(void)
{
    if (g_hDisplay)
        SetWindowText(g_hDisplay, g_buf);
}

static void FormatDouble(double v, WCHAR *out, int cch)
{
    WCHAR tmp[64];
    int len;
    (void)cch;
    wsprintf(tmp, L"%ld", (long)v);
    if ((double)((long)v) == v && v > -2000000000.0 && v < 2000000000.0)
    {
        lstrcpy(out, tmp);
        return;
    }
    swprintf(tmp, L"%.10g", v);
    len = lstrlen(tmp);
    if (len >= 60) tmp[60] = 0;
    lstrcpy(out, tmp);
}

static double ParseDisplay(void)
{
    return wcstod(g_buf, NULL);
}

static void ComputePending(void)
{
    double cur = ParseDisplay();
    if (g_op == L'+') g_accum += cur;
    else if (g_op == L'-') g_accum -= cur;
    else if (g_op == L'*') g_accum *= cur;
    else if (g_op == L'/')
    {
        if (cur == 0.0)
        {
            lstrcpy(g_buf, L"Error");
            g_op = 0;
            g_newEntry = TRUE;
            UpdateDisplay();
            return;
        }
        g_accum /= cur;
    }
    else
    {
        g_accum = cur;
    }
    FormatDouble(g_accum, g_buf, 64);
    UpdateDisplay();
}

static void HandleButton(int idx)
{
    int len;
    const WCHAR *lbl = g_btnLabels[idx];

    if (lstrcmp(lbl, L"C") == 0)
    {
        g_accum = 0.0;
        g_op = 0;
        g_newEntry = TRUE;
        lstrcpy(g_buf, L"0");
        UpdateDisplay();
    }
    else if (lstrcmp(lbl, L"CE") == 0)
    {
        g_newEntry = TRUE;
        lstrcpy(g_buf, L"0");
        UpdateDisplay();
    }
    else if (lstrcmp(lbl, L"<-") == 0)
    {
        if (!g_newEntry)
        {
            len = lstrlen(g_buf);
            if (len > 1) g_buf[len - 1] = 0;
            else { lstrcpy(g_buf, L"0"); g_newEntry = TRUE; }
            UpdateDisplay();
        }
    }
    else if (lstrcmp(lbl, L"+/-") == 0)
    {
        if (g_buf[0] == L'-')
        {
            lstrcpy(g_buf, g_buf + 1);
        }
        else if (lstrcmp(g_buf, L"0") != 0 && lstrcmp(g_buf, L"Error") != 0)
        {
            WCHAR tmp[64];
            tmp[0] = L'-';
            lstrcpy(tmp + 1, g_buf);
            lstrcpy(g_buf, tmp);
        }
        UpdateDisplay();
    }
    else if (lstrcmp(lbl, L".") == 0)
    {
        if (g_newEntry)
        {
            lstrcpy(g_buf, L"0.");
            g_newEntry = FALSE;
        }
        else if (wcschr(g_buf, L'.') == NULL && lstrlen(g_buf) < 20)
        {
            lstrcat(g_buf, L".");
        }
        UpdateDisplay();
    }
    else if (lbl[0] >= L'0' && lbl[0] <= L'9' && lbl[1] == 0)
    {
        if (g_newEntry || lstrcmp(g_buf, L"0") == 0 || lstrcmp(g_buf, L"Error") == 0)
        {
            g_buf[0] = lbl[0];
            g_buf[1] = 0;
            g_newEntry = FALSE;
        }
        else if (lstrlen(g_buf) < 20)
        {
            len = lstrlen(g_buf);
            g_buf[len] = lbl[0];
            g_buf[len + 1] = 0;
        }
        UpdateDisplay();
    }
    else if (lbl[0] == L'+' || lbl[0] == L'-' || lbl[0] == L'*' || lbl[0] == L'/')
    {
        if (!g_newEntry && g_op != 0)
            ComputePending();
        else
            g_accum = ParseDisplay();
        g_op = lbl[0];
        g_newEntry = TRUE;
    }
    else if (lbl[0] == L'=')
    {
        if (g_op != 0)
        {
            ComputePending();
            g_op = 0;
        }
        g_newEntry = TRUE;
    }
}

static LRESULT CALLBACK CalcWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam)
{
    int i;
    switch (msg)
    {
    case WM_CREATE:
        g_hDisplay = CreateWindow(L"EDIT", L"0",
            WS_CHILD | WS_VISIBLE | WS_BORDER | ES_RIGHT | ES_READONLY,
            8, 8, 212, 28, hwnd, (HMENU)ID_DISPLAY, NULL, NULL);
        for (i = 0; i < 20; i++)
        {
            int row = i / 4;
            int col = i % 4;
            CreateWindow(L"BUTTON", g_btnLabels[i],
                WS_CHILD | WS_VISIBLE | BS_PUSHBUTTON,
                8 + col * 54, 44 + row * 38, 50, 34,
                hwnd, (HMENU)(ID_BTN_BASE + i), NULL, NULL);
        }
        return 0;

    case WM_COMMAND:
        if (LOWORD(wParam) >= ID_BTN_BASE && LOWORD(wParam) < ID_BTN_BASE + 20)
        {
            HandleButton(LOWORD(wParam) - ID_BTN_BASE);
            SetFocus(hwnd);
        }
        return 0;

    case WM_CHAR:
        switch ((WCHAR)wParam)
        {
        case L'0': HandleButton(17); break;
        case L'1': HandleButton(12); break;
        case L'2': HandleButton(13); break;
        case L'3': HandleButton(14); break;
        case L'4': HandleButton(8);  break;
        case L'5': HandleButton(9);  break;
        case L'6': HandleButton(10); break;
        case L'7': HandleButton(4);  break;
        case L'8': HandleButton(5);  break;
        case L'9': HandleButton(6);  break;
        case L'.': HandleButton(18); break;
        case L'+': HandleButton(15); break;
        case L'-': HandleButton(11); break;
        case L'*': HandleButton(7);  break;
        case L'/': HandleButton(3);  break;
        case L'=':
        case L'\r': HandleButton(19); break;
        case L'\b': HandleButton(2);  break;
        case 27:    HandleButton(0);  break;
        default: break;
        }
        return 0;

    case WM_DESTROY:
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
    wc.lpfnWndProc   = CalcWndProc;
    wc.hInstance     = hInst;
    wc.hbrBackground = (HBRUSH)(COLOR_BTNFACE + 1);
    wc.lpszClassName = L"J20KCalcClass";
    RegisterClass(&wc);

    hwnd = CreateWindow(L"J20KCalcClass", L"Calculator",
        WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX,
        180, 30, 236, 268, NULL, NULL, hInst, NULL);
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
