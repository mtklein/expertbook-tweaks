name := 0010-expertbook__touchpad-stray-taps

$(name).bpf.o: $(name).bpf.c vmlinux.h
	clang -O2 -g -Wall -target bpf -D__TARGET_ARCH_x86 -I. -c $< -o $@

vmlinux.h:
	bpftool btf dump file /sys/kernel/btf/vmlinux format c > $@
