; ============================================================================
; boot4.asm — Phase 4: switch from real mode to 32-bit protected mode
;
; Build:  nasm -f bin boot4.asm -o boot4.bin
; Run:    qemu-system-x86_64 -drive format=raw,file=boot4.bin
;
; What it does:
;   1. Prints a real-mode message via BIOS (proving we're in RM).
;   2. Enables A20, loads a GDT, sets CR0.PE, far-jumps to 32-bit code.
;   3. In PM, writes a message to VGA memory at 0xB8000 (no BIOS available).
;   4. Halts.
; ============================================================================

[BITS 16]
[ORG 0x7C00]

start:
    jmp 0x0000:.flush
.flush:
    cli                         ; interrupts off — required for transition
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7C00
    cld
    sti                         ; re-enable so BIOS print works

    ; ------------------------------------------------------------------------
    ; Step 1: prove we're in real mode by using BIOS to print.
    ; ------------------------------------------------------------------------
    mov si, msg_rm
    call print_string

    ; ------------------------------------------------------------------------
    ; Step 2: enable A20 via Fast A20 port (0x92).
    ; Read current value, set bit 1 (A20 enable), clear bit 0 (which would
    ; trigger a hardware reset!), write back.
    ; ------------------------------------------------------------------------
    in al, 0x92                 ; read system control port A
    test al, 2
    jnz .a20_done               ; already on → skip
    or al, 2                    ; set A20-enable bit
    and al, 0xFE                ; clear soft-reset bit (CRITICAL: do not reset)
    out 0x92, al
.a20_done:

    ; ------------------------------------------------------------------------
    ; Step 3: from here on, interrupts must stay off until we've set up
    ; an IDT in protected mode (we don't, in this demo — we just hlt).
    ; ------------------------------------------------------------------------
    cli

    ; ------------------------------------------------------------------------
    ; Step 4: load the GDT register.
    ; lgdt reads 6 bytes: 2-byte limit + 4-byte linear base.
    ; ------------------------------------------------------------------------
    lgdt [gdt_descriptor]

    ; ------------------------------------------------------------------------
    ; Step 5: flip the PE bit in CR0.
    ; CR0 is a control register — accessible only via `mov` to/from it.
    ; ------------------------------------------------------------------------
    mov eax, cr0
    or eax, 1                   ; PE (Protection Enable) bit
    mov cr0, eax

    ; ------------------------------------------------------------------------
    ; Step 6: the magic far jump. After this:
    ;   - CS holds selector 0x08 (our code descriptor)
    ;   - prefetch queue is flushed
    ;   - subsequent instructions are decoded as 32-bit
    ; The encoding here is a 16-bit far jump (we're still in [BITS 16])
    ; but the CPU is already in PM (we just set PE), so the segment field
    ; is interpreted as a *selector* into the GDT, not a real-mode segment.
    ; ------------------------------------------------------------------------
    jmp CODE_SEG:protected_mode_entry

; ============================================================================
; print_string — real-mode BIOS print (used only before the switch).
; ============================================================================
print_string:
    pusha
.loop:
    lodsb
    test al, al
    jz .done
    mov ah, 0x0E
    mov bh, 0x00
    int 0x10
    jmp .loop
.done:
    popa
    ret

; ============================================================================
; The Global Descriptor Table.
; Three 8-byte entries: null, 32-bit code, 32-bit data.
; ============================================================================
gdt_start:

gdt_null:                       ; required null descriptor (selector 0x00)
    dq 0                        ; dq = define quad-word (8 bytes) of zero

gdt_code:                       ; selector 0x08
    dw 0xFFFF                   ; limit bits 0-15
    dw 0x0000                   ; base bits 0-15
    db 0x00                     ; base bits 16-23
    db 10011010b                ; access:  P=1 DPL=0 S=1 type=1010 (code,r/x)
    db 11001111b                ; flags:   G=1 D=1 L=0 0 | limit hi = 0xF
    db 0x00                     ; base bits 24-31

gdt_data:                       ; selector 0x10
    dw 0xFFFF
    dw 0x0000
    db 0x00
    db 10010010b                ; access:  P=1 DPL=0 S=1 type=0010 (data,r/w)
    db 11001111b                ; flags:   G=1 D=1 L=0 0 | limit hi = 0xF
    db 0x00

gdt_end:

gdt_descriptor:
    dw gdt_end - gdt_start - 1  ; GDT size in bytes minus 1
    dd gdt_start                ; linear address of GDT (we're at low memory)

; Selectors are *offsets* into the GDT.
; gdt_code is at offset 8 from gdt_start → selector 0x08.
; gdt_data is at offset 16 → selector 0x10.
CODE_SEG equ gdt_code - gdt_start
DATA_SEG equ gdt_data - gdt_start

; ============================================================================
; 32-bit protected-mode code starts here.
; ============================================================================
[BITS 32]
protected_mode_entry:
    ; ------------------------------------------------------------------------
    ; Step 7: reload data segment registers with the data selector.
    ; They still hold real-mode values; the CPU will fault on the next
    ; memory access until we fix them.
    ; ------------------------------------------------------------------------
    mov ax, DATA_SEG
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax

    ; ------------------------------------------------------------------------
    ; Step 8: set up a real 32-bit stack. 0x90000 is a conventional choice —
    ; well above our code, well below the BIOS area at 0x9FC00.
    ; ------------------------------------------------------------------------
    mov esp, 0x90000

    ; ------------------------------------------------------------------------
    ; Step 9: write a message to VGA text-mode memory at 0xB8000.
    ; Each on-screen cell is 2 bytes: [ASCII][attribute].
    ; Attribute 0x0F = white foreground, black background.
    ; ------------------------------------------------------------------------
    mov edi, 0xB8000            ; destination = VGA buffer
    mov esi, msg_pm             ; source = our string
    mov ah, 0x0F                ; attribute byte we'll write alongside each char

.vga_loop:
    mov al, [esi]               ; load next char
    test al, al
    jz .hang                    ; end of string?
    mov [edi], ax               ; write (char in AL) + (attr in AH) as one word
    add edi, 2                  ; advance to next cell
    inc esi
    jmp .vga_loop

.hang:
    cli
    hlt
    jmp .hang

; ============================================================================
; Data
; ============================================================================
msg_rm: db "RM: switching to 32-bit PM...", 0x0D, 0x0A, 0
msg_pm: db "PM: hello from 32-bit protected mode!", 0

; ============================================================================
; Boot signature
; ============================================================================
times 510-($-$$) db 0
dw 0xAA55
