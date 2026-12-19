/* kernel.ld -- KiteOS kernel: first 64 KiB of RAM */
OUTPUT_ARCH(riscv)
ENTRY(_start)
MEMORY { KRAM (rwx) : ORIGIN = 0x80000000, LENGTH = 64K }
SECTIONS
{
  .text : { *(.text.start) *(.text .text.*) } > KRAM
  .rodata : { *(.rodata .rodata.* .srodata .srodata.*) } > KRAM
  .data : { *(.data .data.* .sdata .sdata.*) } > KRAM
  .bss (NOLOAD) : ALIGN(16) {
      __bss_start = .;
      *(.bss .bss.* .sbss .sbss.* COMMON)
      . = ALIGN(16);
      __bss_end = .;
      . += 4096;                     /* kernel (trap) stack */
      __kstack_top = .;
  } > KRAM
  __kernel_end = .;
}
