OUTPUT_FORMAT("elf32-sh")
OUTPUT_ARCH(sh)
ENTRY(_start)

MEMORY
{
    ROM (rx) : ORIGIN = 0xA0000000, LENGTH = 16K
}

SECTIONS
{
    . = ORIGIN(ROM);

    /*
     * The CPU executes Area-0 ROM through the uncached P2 alias at A0000000.
     * Give all code its real CPU-visible VMA, but a zero-based load address so
     * objcopy emits a compact binary whose byte 0 is ROM offset 0.
     */
    .text : AT(0)
    {
        KEEP(*(.text.boot))
        *(.text .text.*)
        *(.rodata .rodata.*)
        *(.sdata .sdata.*)
        . = ALIGN(4);
    } > ROM

    ASSERT(ADDR(.text) == 0xA0000000, "ROM VMA must match the reset P2 alias")
    ASSERT(LOADADDR(.text) == 0, "ROM binary load address must be zero")
    ASSERT(SIZEOF(.text) <= LENGTH(ROM), "boot ROM exceeds 16 KiB")

    /DISCARD/ :
    {
        *(.comment)
        *(.note .note.*)
        *(.eh_frame .eh_frame.*)
        *(.gcc_except_table .gcc_except_table.*)
        *(.got .got.*)
        *(.plt .plt.*)
    }
}
