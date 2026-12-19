/* user.ld -- KiteOS user image: code + read-only data only, executed in
 * U-mode from the shared UX window. Writable globals are forbidden (each task
 * may only write its own 4 KiB slot), so .data/.bss must be empty. */
OUTPUT_ARCH(riscv)
ENTRY(__app_table)
MEMORY { UTEXT (rx) : ORIGIN = 0x80010000, LENGTH = 32K }
SECTIONS
{
  .text : { KEEP(*(.apptable)) *(.text .text.*) } > UTEXT
  .rodata : { *(.rodata .rodata.* .srodata .srodata.*) } > UTEXT
  .data : { *(.data .data.* .sdata .sdata.*) *(.bss .bss.* .sbss .sbss.* COMMON) } > UTEXT
  __user_end = .;
}
ASSERT(SIZEOF(.data) == 0, "user programs must not have writable globals")
