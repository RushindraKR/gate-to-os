# KiteOS build: kernel (M-mode) + user image (U-mode programs) -> one RAM image
#   make            -> ../build/sw/kiteos.hex (load with +firmware=...)
#   make TICK=50000 -> different timer tick
CC      := clang
OBJCOPY := llvm-objcopy
OBJDUMP := llvm-objdump
TICK    ?= 20000
B       := ../build/sw
ARCH    := --target=riscv32 -march=rv32im_zicsr -mabi=ilp32 -mcmodel=medany -mno-relax
CFLAGS  := $(ARCH) -O2 -g -ffreestanding -fno-builtin -nostdlib -fno-common \
           -Wall -Wextra -Wno-unused-parameter -Iinclude -Ilib -DTICK_CYCLES=$(TICK)u
LDFLAGS := $(ARCH) -nostdlib -fuse-ld=lld -Wl,--gc-sections

KSRC := kernel/start.S kernel/kmain.c kernel/sched.c kernel/syscall.c kernel/console.c lib/klib.c
USRC := user/crt.c user/ulib.c user/apps/sh.c user/apps/misc.c user/apps/bench.c \
        user/apps/attack.c lib/klib.c

all: $(B)/kiteos.hex

$(B)/kernel.elf: $(KSRC) kernel/kernel.ld kernel/kernel.h include/kite.h
	@mkdir -p $(B)
	$(CC) $(CFLAGS) $(LDFLAGS) -Wl,-Map,$@.map -T kernel/kernel.ld $(KSRC) -o $@

$(B)/user.elf: $(USRC) user/user.ld user/ulib.h include/kite.h
	@mkdir -p $(B)
	$(CC) $(CFLAGS) $(LDFLAGS) -Wl,-Map,$@.map -Wl,--undefined=__app_table -T user/user.ld $(USRC) -o $@

$(B)/kiteos.bin: $(B)/kernel.elf $(B)/user.elf
	$(OBJCOPY) -O binary $(B)/kernel.elf $(B)/kernel.bin
	$(OBJCOPY) -O binary $(B)/user.elf $(B)/user.bin
	python3 ../tools/mkimage.py $(B)/kernel.bin $(B)/user.bin $@
	@$(OBJDUMP) -d $(B)/kernel.elf > $(B)/kernel.dis
	@$(OBJDUMP) -d $(B)/user.elf > $(B)/user.dis

$(B)/kiteos.hex: $(B)/kiteos.bin
	python3 ../tools/elf2hex.py $< $@

clean:
	rm -f ../build/sw/*.elf ../build/sw/*.bin ../build/sw/*.hex ../build/sw/*.map ../build/sw/*.dis
.PHONY: all clean
