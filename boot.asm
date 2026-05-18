; ============================================================================
; boot.asm — Phase 1: minimal 512-byte boot sector
;
; Build:  nasm -f bin boot.asm -o boot.bin
; Run:    qemu-system-x86_64 -drive format=raw,file=boot.bin
; Inspect: xxd boot.bin
;
; The BIOS will load this file's 512 bytes to physical address 0x7C00 and
; jump there. CPU is in 16-bit real mode. We have no OS, no stdlib, no heap.
; ============================================================================

[BITS 16]               ; Tell NASM to assemble 16-bit instructions.
                        ; (real mode is 16-bit; in 32-bit mode many of the
                        ; same mnemonics encode differently.)

[ORG 0x7C00]            ; Tell NASM: assume this code will run at physical
                        ; address 0x7C00. Any label-to-address calculation
                        ; (e.g. `mov si, msg`) will use 0x7C00-relative values.
                        ; Without this, labels would be relative to 0 and
                        ; `mov si, msg` would load the wrong address.

start:
    ; ------------------------------------------------------------------------
    ; Step 1: Normalize CS to a known value with a far jump.
    ; BIOS may enter with CS:IP = 0000:7C00  OR  07C0:0000 (same physical addr).
    ; A far jump (segment + offset) explicitly sets CS to 0x0000 so all
    ; subsequent code uses the same convention as our [ORG 0x7C00] assumption.
    ; ------------------------------------------------------------------------
    jmp 0x0000:.flush   ; Far jump: sets CS=0x0000, IP=offset of .flush.

.flush:
    ; ------------------------------------------------------------------------
    ; Step 2: Disable interrupts while we set up segment registers + stack.
    ; If an interrupt fired with a half-set-up SS:SP, the CPU would push
    ; return state onto a garbage stack and crash. We re-enable after.
    ; ------------------------------------------------------------------------
    cli                 ; CLear Interrupt flag — masks maskable hardware ints.

    ; ------------------------------------------------------------------------
    ; Step 3: Zero out the data segment registers so DS:offset == offset.
    ; We can't `mov ds, 0x0000` directly — segment registers can only be
    ; loaded from another register or memory. Hence the xor + mov dance.
    ; ------------------------------------------------------------------------
    xor ax, ax          ; ax = 0 (xor reg,reg is the canonical zero idiom;
                        ; 2 bytes, faster than `mov ax, 0` which is 3 bytes)
    mov ds, ax          ; DS = 0  — so `mov si, msg` then `lodsb` works correctly
    mov es, ax          ; ES = 0  — extra segment, also normalized
    mov ss, ax          ; SS = 0  — stack segment

    ; ------------------------------------------------------------------------
    ; Step 4: Set up the stack. SP grows DOWNWARD. We point it at 0x7C00,
    ; meaning the first push will write to 0x7BFE..0x7BFF (just below our code).
    ; Stack can grow down toward 0x0500 — plenty of room.
    ; ------------------------------------------------------------------------
    mov sp, 0x7C00      ; SS:SP = 0000:7C00 — stack top sits right below us.

    sti                 ; SeT Interrupt flag — re-enable interrupts. Safe now.

    ; ------------------------------------------------------------------------
    ; Step 5: Print the message using BIOS teletype (INT 0x10, AH=0x0E).
    ; Strategy: point SI at the string, loop: load byte, if zero stop, else
    ; call INT 0x10 to print it, repeat.
    ; ------------------------------------------------------------------------
    mov si, msg         ; SI = address of message (DS:SI is the source pointer
                        ; convention used by lodsb and the string instructions)

.print_loop:
    lodsb               ; Load byte at DS:SI into AL, then SI++.
                        ; Single-byte instruction; this is why DS=0 matters.
    test al, al         ; Set flags based on AL & AL (cheap "is AL zero?")
    jz .hang            ; If zero → end of string → jump to hang.

    mov ah, 0x0E        ; BIOS teletype function number.
    mov bh, 0x00        ; Page 0 (single video page in text mode).
    mov bl, 0x07        ; Light grey on black (ignored in most text modes).
    int 0x10            ; Fire BIOS video interrupt. Returns with AL preserved.

    jmp .print_loop     ; Next character.

.hang:
    ; ------------------------------------------------------------------------
    ; Step 6: Halt forever. `hlt` puts the CPU in low-power state until the
    ; next interrupt; we wrap it in a loop because an interrupt would wake it.
    ; ------------------------------------------------------------------------
    cli                 ; Mask interrupts so hlt truly sleeps until reset.
    hlt                 ; Halt CPU until next external event.
    jmp .hang           ; In case hlt wakes (NMI), loop back.

; ============================================================================
; Data
; ============================================================================
msg: db "Hello from bootloader", 0x0D, 0x0A, 0
    ; 0x0D = carriage return, 0x0A = line feed.
    ; Terminating 0 byte so .print_loop knows when to stop.
    ; NASM `db` = define bytes. The string + CR/LF + NUL is laid out inline.

; ============================================================================
; Boot signature
; ============================================================================
times 510-($-$$) db 0   ; Pad with zeros up to byte 510.
                        ; $  = current address  (e.g. 0x7C00 + bytes_emitted)
                        ; $$ = start of section (0x7C00 because of ORG)
                        ; $-$$ = how many bytes we've emitted so far.
                        ; times N db 0 = emit N zero bytes.

dw 0xAA55               ; The boot signature at bytes 510-511.
                        ; Stored little-endian, so on disk this is:
                        ;   byte 510 = 0x55
                        ;   byte 511 = 0xAA
                        ; BIOS checks for exactly this pattern. No 0xAA55 = no boot.
