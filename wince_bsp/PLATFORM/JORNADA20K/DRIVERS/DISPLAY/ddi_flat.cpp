//
// Jornada-20K Flat Framebuffer Display Driver (ddi_flat.dll)
// Maps HD64461 HDMI VRAM at 0xB2000000 (phys 0x12000000), 640x240 16bpp RGB565
//

#include <windows.h>
#include <types.h>
#include <pkfuncs.h>
#include <winddi.h>
#include <emul.h>
#include <gpe.h>

INSTANTIATE_GPE_ZONES(0x3, "DDI_FLAT", "unused1", "unused2")

static ULONG gBitMasks16[3] = { 0xF800, 0x07E0, 0x001F };

class JornadaFlatGPE : public GPE
{
private:
    GPEMode          m_ModeInfo;
    void            *m_pVirtualFrameBuffer;
    DWORD            m_dwFrameBufferPhys;
    DWORD            m_cbStride;
    volatile USHORT *m_pHdRegs;
    BOOL             m_bHdRegsMapped;

public:
    JornadaFlatGPE();
    virtual ~JornadaFlatGPE();

    virtual int     NumModes();
    virtual SCODE   SetMode(int modeId, HPALETTE *pPalette);
    virtual SCODE   GetModeInfo(GPEMode *pMode, int modeNo);
    virtual int     InVBlank();
    virtual SCODE   SetPalette(const PALETTEENTRY *src, unsigned short firstEntry, unsigned short numEntries);
    virtual SCODE   AllocSurface(GPESurf **ppSurf, int width, int height, EGPEFormat format, int surfaceFlags);
    virtual SCODE   Line(GPELineParms *pLineParms, EGPEPhase phase);
    virtual SCODE   BltPrepare(GPEBltParms *pBltParms);
    virtual SCODE   BltComplete(GPEBltParms *pBltParms);
    virtual SCODE   SetPointerShape(GPESurf *pMask, GPESurf *pColorSurf, int xHot, int yHot, int cx, int cy);
    virtual SCODE   MovePointer(int x, int y);
};

static GPE *g_pGPE = NULL;

BOOL APIENTRY GPEEnableDriver(
    ULONG iEngineVersion,
    ULONG cj,
    DRVENABLEDATA *pded,
    PENGCALLBACKS pEngCallbacks);

BOOL APIENTRY DrvEnableDriver(
    ULONG iEngineVersion,
    ULONG cj,
    DRVENABLEDATA *pded,
    PENGCALLBACKS pEngCallbacks)
{
    RETAILMSG(1, (TEXT("[DDI_FLAT] DrvEnableDriver called!\r\n")));
    return GPEEnableDriver(iEngineVersion, cj, pded, pEngCallbacks);
}

extern "C" PULONG APIENTRY DrvGetMasks(DHPDEV dhpdev)
{
    return gBitMasks16;
}

void RegisterDDHALAPI(void)
{
}

GPE *GetGPE(void)
{
    if (!g_pGPE)
    {
        g_pGPE = new JornadaFlatGPE();
    }
    return g_pGPE;
}

JornadaFlatGPE::JornadaFlatGPE()
{
    DWORD width = 640;
    DWORD height = 360;
    DWORD bpp = 16;
    DWORD fbAddr = 0xB2000000;
    HKEY hKey = NULL;

    if (RegOpenKeyEx(HKEY_LOCAL_MACHINE, TEXT("Drivers\\Display\\Flat"), 0, 0, &hKey) == ERROR_SUCCESS)
    {
        DWORD dwType, dwSize, dwVal;
        dwSize = sizeof(DWORD);
        if (RegQueryValueEx(hKey, TEXT("Width"), NULL, &dwType, (LPBYTE)&dwVal, &dwSize) == ERROR_SUCCESS)
            width = dwVal;
        dwSize = sizeof(DWORD);
        if (RegQueryValueEx(hKey, TEXT("Height"), NULL, &dwType, (LPBYTE)&dwVal, &dwSize) == ERROR_SUCCESS)
            height = dwVal;
        dwSize = sizeof(DWORD);
        if (RegQueryValueEx(hKey, TEXT("Bpp"), NULL, &dwType, (LPBYTE)&dwVal, &dwSize) == ERROR_SUCCESS)
            bpp = dwVal;
        dwSize = sizeof(DWORD);
        if (RegQueryValueEx(hKey, TEXT("FrameBuffer"), NULL, &dwType, (LPBYTE)&dwVal, &dwSize) == ERROR_SUCCESS)
            fbAddr = dwVal;
        RegCloseKey(hKey);
    }

    m_nScreenWidth  = (int)width;
    m_nScreenHeight = (int)height;
    m_cbStride      = width * (bpp / 8);

    m_ModeInfo.modeId    = 0;
    m_ModeInfo.width     = m_nScreenWidth;
    m_ModeInfo.height    = m_nScreenHeight;
    m_ModeInfo.Bpp       = (int)bpp;
    m_ModeInfo.frequency = 60;
    m_ModeInfo.format    = (bpp == 8) ? gpe8Bpp : gpe16Bpp;
    m_pMode              = &m_ModeInfo;

    // Strip SH3 P1/P2 high bits to get physical address (0xB2000000 -> 0x12000000)
    m_dwFrameBufferPhys = fbAddr & 0x1FFFFFFF;

    DWORD fbSize = m_cbStride * height;
    // Round up to 4KB page boundary
    fbSize = (fbSize + 0xFFF) & ~0xFFF;

    m_pVirtualFrameBuffer = VirtualAlloc(0, fbSize, MEM_RESERVE, PAGE_NOACCESS);
    if (m_pVirtualFrameBuffer)
    {
        if (!VirtualCopy(m_pVirtualFrameBuffer, (LPVOID)(m_dwFrameBufferPhys >> 8), fbSize,
                         PAGE_READWRITE | PAGE_NOCACHE | PAGE_PHYSICAL))
        {
            RETAILMSG(1, (TEXT("DDI_FLAT: VirtualCopy failed!\r\n")));
            VirtualFree(m_pVirtualFrameBuffer, 0, MEM_RELEASE);
            m_pVirtualFrameBuffer = NULL;
        }
    }

    // Map HD64461 LCDC/Cursor registers at phys 0x10001000 (4KB page: LCDCCR=0x004, HOT=0x040, RAM=0x100)
    m_pHdRegs = NULL;
    m_bHdRegsMapped = FALSE;
    {
        LPVOID pRegs = VirtualAlloc(0, 4096, MEM_RESERVE, PAGE_NOACCESS);
        if (pRegs)
        {
            if (VirtualCopy(pRegs, (LPVOID)(0x10001000UL >> 8), 4096,
                            PAGE_READWRITE | PAGE_NOCACHE | PAGE_PHYSICAL))
            {
                m_pHdRegs = (volatile USHORT *)pRegs;
                m_bHdRegsMapped = TRUE;
            }
            else
            {
                VirtualFree(pRegs, 0, MEM_RELEASE);
            }
        }
        if (!m_pHdRegs)
        {
            m_pHdRegs = (volatile USHORT *)0xB0001000UL;
        }
        // Keep Display ON + FPGA HW cursor ON
        m_pHdRegs[0x004 / 2] = 0x8001;
    }

    if (m_pVirtualFrameBuffer)
    {
        memset(m_pVirtualFrameBuffer, 0, m_cbStride * height);
        m_pPrimarySurface = new GPESurf(m_nScreenWidth, m_nScreenHeight,
                                        m_pVirtualFrameBuffer, (int)m_cbStride,
                                        m_ModeInfo.format);
        RETAILMSG(1, (TEXT("[DDI_FLAT] DrvEnablePDEV/Surface: %dx%dx%dbpp virt=0x%08X phys=0x%08X hdregs=0x%08X\r\n"),
                  m_nScreenWidth, m_nScreenHeight, m_ModeInfo.Bpp,
                  m_pVirtualFrameBuffer, m_dwFrameBufferPhys, (DWORD)m_pHdRegs));
    }
    else
    {
        m_pPrimarySurface = new GPESurf(m_nScreenWidth, m_nScreenHeight, m_ModeInfo.format);
    }
}

JornadaFlatGPE::~JornadaFlatGPE()
{
    if (m_pPrimarySurface)
    {
        delete m_pPrimarySurface;
        m_pPrimarySurface = NULL;
    }
    if (m_pVirtualFrameBuffer)
    {
        VirtualFree(m_pVirtualFrameBuffer, 0, MEM_RELEASE);
        m_pVirtualFrameBuffer = NULL;
    }
    if (m_bHdRegsMapped && m_pHdRegs)
    {
        VirtualFree((LPVOID)m_pHdRegs, 0, MEM_RELEASE);
        m_pHdRegs = NULL;
        m_bHdRegsMapped = FALSE;
    }
}

int JornadaFlatGPE::NumModes()
{
    return 1;
}

SCODE JornadaFlatGPE::GetModeInfo(GPEMode *pMode, int modeNo)
{
    if (modeNo != 0)
        return E_INVALIDARG;
    *pMode = m_ModeInfo;
    return S_OK;
}

SCODE JornadaFlatGPE::SetMode(int modeId, HPALETTE *pPalette)
{
    RETAILMSG(1, (TEXT("[DDI_FLAT] SetMode(%d) called!\r\n"), modeId));
    if (modeId != 0)
        return E_INVALIDARG;

    if (pPalette && m_ModeInfo.Bpp == 16)
    {
        *pPalette = EngCreatePalette(PAL_BITFIELDS, 0, NULL,
                                     gBitMasks16[0], gBitMasks16[1], gBitMasks16[2]);
    }
    return S_OK;
}

int JornadaFlatGPE::InVBlank()
{
    return 0;
}

SCODE JornadaFlatGPE::SetPalette(const PALETTEENTRY *src, unsigned short firstEntry, unsigned short numEntries)
{
    return S_OK;
}

SCODE JornadaFlatGPE::AllocSurface(GPESurf **ppSurf, int width, int height, EGPEFormat format, int surfaceFlags)
{
    *ppSurf = new GPESurf(width, height, format);
    if (*ppSurf && (*ppSurf)->Buffer())
        return S_OK;
    if (*ppSurf)
    {
        delete *ppSurf;
        *ppSurf = NULL;
    }
    return E_OUTOFMEMORY;
}

SCODE JornadaFlatGPE::Line(GPELineParms *pLineParms, EGPEPhase phase)
{
    if (phase == gpeSingle || phase == gpePrepare)
    {
        pLineParms->pLine = &GPE::EmulatedLine;
    }
    return S_OK;
}

SCODE JornadaFlatGPE::BltPrepare(GPEBltParms *pBltParms)
{
    pBltParms->pBlt = &GPE::EmulatedBlt;
    return S_OK;
}

SCODE JornadaFlatGPE::BltComplete(GPEBltParms *pBltParms)
{
    return S_OK;
}

SCODE JornadaFlatGPE::SetPointerShape(GPESurf *pMask, GPESurf *pColorSurf, int xHot, int yHot, int cx, int cy)
{
    volatile USHORT *pCurRam;
    int row, bx;

    (void)pColorSurf;

    if (!m_pHdRegs)
        return S_OK;

    pCurRam = &m_pHdRegs[0x100 / 2];

    if (!pMask || !pMask->Buffer() || cx <= 0 || cy <= 0)
    {
        for (row = 0; row < 128; row++)
            pCurRam[row] = 0x00FF;
        return S_OK;
    }

    // Write cursor hotspot (yHot in [12:8], xHot in [4:0])
    m_pHdRegs[0x040 / 2] = (USHORT)(((yHot & 0x1F) << 8) | (xHot & 0x1F));

    {
        const BYTE *pBase = (const BYTE *)pMask->Buffer();
        int stride = pMask->Stride();
        int maxRows = (cy > 32) ? 32 : cy;
        int validBytes = (cx + 7) / 8;
        int remBits = cx & 7;
        BYTE rightMask = (remBits != 0) ? (BYTE)(0xFFU << (8 - remBits)) : 0xFF;

        if (validBytes > 4)
            validBytes = 4;

        for (row = 0; row < 32; row++)
        {
            const BYTE *pAndRow = (row < maxRows) ? (pBase + row * stride) : NULL;
            const BYTE *pXorRow = (row < maxRows) ? (pBase + (row + cy) * stride) : NULL;

            for (bx = 0; bx < 4; bx++)
            {
                BYTE andByte = 0xFF;
                BYTE xorByte = 0x00;

                if (pAndRow && bx < validBytes)
                {
                    andByte = pAndRow[bx];
                    xorByte = pXorRow[bx];

                    if (cx < 32 && remBits != 0 && bx == (cx >> 3))
                    {
                        andByte = (BYTE)(andByte | (BYTE)(~rightMask));
                        xorByte = (BYTE)(xorByte & rightMask);
                    }
                }

                pCurRam[row * 4 + bx] = (USHORT)(((USHORT)xorByte << 8) | (USHORT)andByte);
            }
        }
    }

    // Ensure HW cursor stays enabled
    m_pHdRegs[0x004 / 2] = 0x8001;
    return S_OK;
}

SCODE JornadaFlatGPE::MovePointer(int x, int y)
{
    (void)y;
    if (m_pHdRegs)
    {
        m_pHdRegs[0x004 / 2] = (x == -1) ? (USHORT)0x0001 : (USHORT)0x8001;
    }
    return S_OK;
}
