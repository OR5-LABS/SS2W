/* Chakra adaptation of riscv-tests env/p/link.ld: everything is linked at
   0x8000_0000, the reset PC of the ISA-test SoC, whose single unified RAM
   holds code and data together (see tb/chakra_isa_soc.sv). */
OUTPUT_ARCH( "riscv" )
ENTRY(_start)

SECTIONS
{
  . = 0x80000000;
  .text.init : { *(.text.init) }
  . = ALIGN(0x1000);
  .tohost : { *(.tohost) }
  . = ALIGN(0x1000);
  .text : { *(.text) }
  . = ALIGN(0x1000);
  .data : { *(.data) *(.data.*) *(.sdata*) *(.rodata) *(.rodata.*) *(.srodata*) }
  .bss : { *(.bss) *(.bss.*) *(.sbss*) *(COMMON) }
  _end = .;
}
