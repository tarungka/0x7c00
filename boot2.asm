; ============================================================================
; boot2.asm — Phase 2: read keys with INT 0x16 and echo them
;
; Build:  nasm -f bin boot2.asm -o boot2.bin
; Run:    qemu-system-x86_64 -drive format=raw,file=boot2.bin
;
; New ideas over Phase 1:
;   - INT 0x16 (BIOS keyboard service)
;   - call/ret with a print_string subroutine
;   - pusha/popa for register preservation
;   - Backspace and Enter handling
; ============================================================================

[BITS 16]
[ORG 0x7C00]

start:
    jmp 0x0000:.flush
.flush:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7C00
    sti

    ; ------------------------------------------------------------------------
    ; Greet the user. SI = source pointer for print_string.
    ; ------------------------------------------------------------------------
    mov si, msg_banner
    call print_string

    mov si, msg_prompt
    call print_string

; ============================================================================
; Main loop: block on keypress, dispatch on the ASCII value.
; ============================================================================
read_loop:
    ; ------------------------------------------------------------------------
    ; INT 0x16, AH=0x00 — blocking read.
    ; Returns: AL = ASCII byte, AH = BIOS scan code.
    ; If the key has no ASCII (e.g. arrow keys), AL=0 and AH=scan code.
    ; ------------------------------------------------------------------------
    mov ah, 0x00
    int 0x16

    ; ------------------------------------------------------------------------
    ; Special keys we handle before echoing.
    ; ------------------------------------------------------------------------
    cmp al, 0x0D            ; Enter? (carriage return)
    je .on_enter
    cmp al, 0x08            ; Backspace?
    je .on_backspace
    cmp al, 0x00            ; Non-ASCII key (arrows, F-keys)?
    je read_loop            ; Ignore for now; Phase 3 will handle them.

    ; ------------------------------------------------------------------------
    ; Echo the character. AL already holds it from INT 0x16.
    ; ------------------------------------------------------------------------
    call putchar
    jmp read_loop

.on_enter:
    ; Print CR + LF so the cursor moves to the next line.
    mov al, 0x0D
    call putchar
    mov al, 0x0A
    call putchar
    ; Re-issue the prompt.
    mov si, msg_prompt
    call print_string
    jmp read_loop

.on_backspace:
    ; Terminal trick: just printing 0x08 only moves the cursor left.
    ; To actually erase the character we print: BS, space, BS.
    ; (This is exactly what most terminals do for backspace.)
    mov al, 0x08
    call putchar
    mov al, 0x20            ; space
    call putchar
    mov al, 0x08
    call putchar
    jmp read_loop

; ============================================================================
; putchar — print AL using BIOS teletype.
;   In:  AL = character to print
;   Out: nothing (AL preserved)
;   Clobbers: nothing visible (we save everything we touch)
; ============================================================================
putchar:
    pusha                   ; Save AX/CX/DX/BX/SP/BP/SI/DI (16 bytes pushed).
    mov ah, 0x0E            ; Teletype function.
    mov bh, 0x00            ; Video page 0.
    mov bl, 0x07            ; Color (ignored in text mode usually).
    int 0x10                ; BIOS prints AL.
    popa                    ; Restore everything. AL is restored too — fine
                            ; because the caller didn't expect us to change it.
    ret                     ; Pop return address into IP, jump back.

; ============================================================================
; print_string — print null-terminated string at DS:SI.
;   In:  DS:SI = pointer to string
;   Out: nothing
;   Clobbers: SI advances past the terminator (we save it via pusha)
; ============================================================================
print_string:
    pusha                   ; Save caller's registers including SI.
.loop:
    lodsb                   ; AL = [DS:SI]; SI++
    test al, al             ; AL == 0?
    jz .done                ; Yes → end of string.
    call putchar            ; Print one char. (Nested call → uses 2 more bytes
                            ; of stack for the return address.)
    jmp .loop
.done:
    popa
    ret

; ============================================================================
; Data
; ============================================================================
msg_banner: db "boot2: keyboard echo (Enter=newline, Backspace=erase)", 0x0D, 0x0A, 0
msg_prompt: db "> ", 0

; ============================================================================
; Boot signature
; ============================================================================
times 510-($-$$) db 0
dw 0xAA55
