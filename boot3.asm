; ============================================================================
; boot3.asm — Phase 3: command loop with help/clear/reboot
;
; Build:  nasm -f bin boot3.asm -o boot3.bin
; Run:    qemu-system-x86_64 -drive format=raw,file=boot3.bin
;
; New ideas:
;   - Line buffer at 0x7E00 (memory outside the boot sector)
;   - read_line / streq subroutines
;   - Dispatch via if-chain using CF as a boolean
;   - I/O ports: `out` to the 8042 keyboard controller for reboot
;   - INT 0x10 AH=0x06 (scroll/clear) and AH=0x02 (set cursor)
; ============================================================================

[BITS 16]
[ORG 0x7C00]

; ----- Compile-time constants (equ = #define, no bytes emitted) -------------
CMD_BUF  equ 0x7E00         ; runtime address of the command buffer
CMD_MAX  equ 63             ; max chars typed (one slot reserved for NUL)

start:
    jmp 0x0000:.flush
.flush:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7C00
    cld                     ; Clear Direction Flag → string ops increment.
                            ; CPU usually starts with DF=0 but be explicit.
    sti

    mov si, msg_banner
    call print_string

; ============================================================================
; main_loop — print prompt, read line, dispatch.
; ============================================================================
main_loop:
    mov si, msg_prompt
    call print_string

    mov di, CMD_BUF         ; ES:DI = destination for stosb in read_line
    call read_line          ; fills CMD_BUF with null-terminated input

    ; --- Skip dispatching empty lines (just whitespace = press Enter) -------
    mov al, [CMD_BUF]
    test al, al
    jz main_loop

    ; --- Dispatch chain ----------------------------------------------------
    ; streq returns CF=1 if DS:SI == DS:DI (null-terminated).
    ; We reload SI/DI each time because streq advances them.

    mov si, CMD_BUF
    mov di, cmd_help
    call streq
    jc .do_help

    mov si, CMD_BUF
    mov di, cmd_clear
    call streq
    jc .do_clear

    mov si, CMD_BUF
    mov di, cmd_reboot
    call streq
    jc .do_reboot

    ; Fall-through: unknown command.
    mov si, msg_unknown
    call print_string
    jmp main_loop

.do_help:
    mov si, msg_help
    call print_string
    jmp main_loop

.do_clear:
    call clear_screen
    jmp main_loop

.do_reboot:
    ; Pulse the CPU reset line via the 8042 keyboard controller.
    ; AL=0xFE = "Pulse Output Line" command (bit 0 = CPU reset).
    mov al, 0xFE
    out 0x64, al
    jmp .do_reboot          ; fallback: spin if the pulse didn't take

; ============================================================================
; read_line — read into ES:DI until Enter; null-terminate; echo as we go.
;   In:  ES:DI = destination buffer
;        CMD_MAX = capacity (we cap at CMD_MAX chars)
;   Out: buffer null-terminated, cursor moved to next line
; ============================================================================
read_line:
    push ax
    push cx
    push di                 ; save start of buffer so we know "have we typed anything?"

    xor cx, cx              ; cx = number of chars typed so far

.loop:
    mov ah, 0x00
    int 0x16                ; AL=ASCII, AH=scan code

    cmp al, 0x0D            ; Enter?
    je .done
    cmp al, 0x08            ; Backspace?
    je .backspace
    cmp al, 0x00            ; non-ASCII key?
    je .loop                ; ignore arrow keys etc.

    cmp cx, CMD_MAX         ; buffer full?
    jae .loop               ; silently drop further input

    stosb                   ; ES:[DI] = AL; DI++
    inc cx
    call putchar            ; echo
    jmp .loop

.backspace:
    test cx, cx             ; nothing typed yet?
    jz .loop                ; then ignore backspace
    dec di                  ; rewind buffer
    dec cx
    ; visual erase trick from Phase 2
    mov al, 0x08
    call putchar
    mov al, 0x20
    call putchar
    mov al, 0x08
    call putchar
    jmp .loop

.done:
    mov al, 0
    stosb                   ; null terminator at end of typed text
    ; Move cursor to next line on screen.
    mov al, 0x0D
    call putchar
    mov al, 0x0A
    call putchar
    pop di
    pop cx
    pop ax
    ret

; ============================================================================
; streq — compare two null-terminated strings.
;   In:  DS:SI = string A
;        DS:DI = string B   (both default to DS in 16-bit mode)
;   Out: CF=1 if equal, CF=0 if not
;   Clobbers: SI, DI, AX advance/change — we save them.
; ============================================================================
streq:
    push si
    push di
    push ax
.loop:
    mov al, [si]
    cmp al, [di]
    jne .neq
    test al, al             ; reached the NUL in both?
    jz .eq
    inc si
    inc di
    jmp .loop
.eq:
    stc                     ; SeT Carry → return "equal"
    jmp .ret
.neq:
    clc                     ; CLear Carry → return "not equal"
.ret:
    pop ax
    pop di
    pop si
    ret

; ============================================================================
; clear_screen — clear the screen and move cursor to (0,0).
; Uses INT 0x10 AH=0x06 ("scroll up window"; AL=0 means clear).
; ============================================================================
clear_screen:
    pusha
    mov ax, 0x0600          ; AH=06 (scroll), AL=0 (clear whole window)
    mov bh, 0x07            ; attribute for blank lines (light grey on black)
    xor cx, cx              ; CH=0, CL=0  → top-left = row 0, col 0
    mov dx, 0x184F          ; DH=24, DL=79 → bottom-right of 80x25 screen
    int 0x10

    mov ah, 0x02            ; set cursor position
    xor bh, bh              ; page 0
    xor dx, dx              ; row 0, col 0
    int 0x10
    popa
    ret

; ============================================================================
; putchar / print_string — same as Phase 2
; ============================================================================
putchar:
    pusha
    mov ah, 0x0E
    mov bh, 0x00
    int 0x10
    popa
    ret

print_string:
    pusha
.loop:
    lodsb
    test al, al
    jz .done
    call putchar
    jmp .loop
.done:
    popa
    ret

; ============================================================================
; Data
; ============================================================================
msg_banner:  db "boot3: type 'help'", 0x0D, 0x0A, 0
msg_prompt:  db "$ ", 0
msg_unknown: db "?", 0x0D, 0x0A, 0
msg_help:    db "commands: help clear reboot", 0x0D, 0x0A, 0
cmd_help:    db "help", 0
cmd_clear:   db "clear", 0
cmd_reboot:  db "reboot", 0

; ============================================================================
; Boot signature
; ============================================================================
times 510-($-$$) db 0
dw 0xAA55
