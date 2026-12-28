;----------------------------------------------------------;
;            Border effect below the screen                ;
;----------------------------------------------------------;
; The bottom of the game's loading screen (jetpac-next: nx_splash.asm, nx_splash_l2.asm), in
; the border below the screen (lines 192-223):
;  - Raster bars bounce up and down: the Copper sets the border colour (ULA palette entry 16,
;    paper black) line by line; every frame the CPU draws the bars into the list and uploads it
;    while the raster is below them.
;  - Layer 2 (320x256, banks 11-15) in front of the bars: a wavy scroller, bold ROM font at
;    double size, chrome gradient, drop shadow.
; SplashOn once, SplashFrame once per frame (waits for line 224). Layer 2 pages are drawn
; through slot 5 (WINDOW5); the ROM stays at $0000 (font, esxDOS).

NR_SPR_LAYERS_H15       = $15
NR_LAYER2_BANK_H12      = $12
NR_CLIP_LAYER2_H18      = $18
NR_CLIP_CONTROL_H1C     = $1C
NR_VIDEO_LINE_LSB_H1F   = $1F
NR_PALETTE_INDEX_H40    = $40
NR_PALETTE_VALUE_H41    = $41
NR_PALETTE_CONTROL_H43  = $43
NR_COPPER_DATA_H60      = $60
NR_COPPER_ADDR_LSB_H61  = $61
NR_COPPER_CONTROL_H62   = $62
NR_LAYER2_CONTROL_H70   = $70
PORT_REG_SELECT_H243B   = $243B
PORT_LAYER2_H123B       = $123B

SP_COP_STOP             = %00'000'000
SP_COP_RUN              = %11'000'000           ; Start at 0, restart in every vertical blank.
SP_COP_H                = 36                    ; WAIT position: end of the right border.
SP_PAL_BORDER           = 16                    ; ULA palette: paper black, the border.

SP_BAR_TOP              = 192                   ; Raster bars: the border below the screen.
SP_BAR_LINES            = 32
SP_BAR_HEIGHT           = 9
SP_BAR_COUNT            = 4
SP_BAR_UPDATE_LINE      = SP_BAR_TOP + SP_BAR_LINES ; Below the bars: update the list.
SP_BAR_ENTRY            = 6                     ; Copper bytes per line: WAIT, colour.
SP_BAR_COLOUR           = 5                     ; Offset of the colour in the entry.

SP_L2_BANK              = 11                    ; 16K banks 11-15: 320x256.
SP_L2_PAGE              = SP_L2_BANK * 2        ; Its first 8K page; one page = 32 columns.
SP_L2_PAGES             = 10
SP_L2_CONTROL           = %00'01'0000           ; NR $70: 320x256, 8-bit.
SP_L2_VISIBLE           = %00000010
SP_L2_TRANSPARENT       = $E3                   ; NR $14 default: colour of index 0.
SP_L2C_SHADOW           = 1
SP_L2C_CHROME           = 2                     ; 16 colours, letter rows 0-15.
SP_L2_TEXT_Y            = 224                   ; Layer 2 line of screen line 192 (border).
SP_L2_FONT_COLUMNS      = 161                   ; Font columns on 320 pixels (2 pixels each), +1.
SP_DMA_PORT             = $6B

    ; Colours change at the end of the line before (in the right border).
    MACRO SP_COP_WAIT line
    DB $80 | (SP_COP_H << 1) | (((line) - 1) >> 8), ((line) - 1) & $FF
    ENDM

    MACRO SP_COP_COLOUR index, colour
    DB NR_PALETTE_INDEX_H40, index, NR_PALETTE_VALUE_H41, colour
    ENDM

;----------------------------------------------------------;
;                         SplashOn                         ;
;----------------------------------------------------------;
; Layer 2 cleared and on over the ULA, its palette, the Copper list running.
SplashOn:
    NEXTREG NR_SPR_LAYERS_H15, 0                ; Sprites, Layer 2, ULA.
    NEXTREG NR_LAYER2_BANK_H12, SP_L2_BANK
    NEXTREG NR_LAYER2_CONTROL_H70, SP_L2_CONTROL
    NEXTREG NR_CLIP_CONTROL_H1C, %00000001
    NEXTREG NR_CLIP_LAYER2_H18, 0               ; X in 2-pixel units: all 320x256.
    NEXTREG NR_CLIP_LAYER2_H18, 159
    NEXTREG NR_CLIP_LAYER2_H18, 0
    NEXTREG NR_CLIP_LAYER2_H18, 255

    LD A, SP_L2_PAGE                            ; Clear (transparent).
.page
    NEXTREG NR_MMU5_H55, A
    LD HL, WINDOW5
    LD DE, WINDOW5 + 1
    LD BC, $1FFF
    LD (HL), 0
    LDIR
    INC A
    CP SP_L2_PAGE + SP_L2_PAGES
    JR NZ, .page

    NEXTREG NR_PALETTE_CONTROL_H43, %0'001'0'0'0'0 ; Edit the first Layer 2 palette.
    NEXTREG NR_PALETTE_INDEX_H40, 0
    LD HL, spL2Palette
    LD B, SP_L2_PALETTE_SIZE
.colour
    LD A, (HL)
    NEXTREG NR_PALETTE_VALUE_H41, A
    INC HL
    DJNZ .colour
    NEXTREG NR_PALETTE_CONTROL_H43, 0           ; Edit the ULA palette (Copper).

    LD BC, PORT_LAYER2_H123B
    LD A, SP_L2_VISIBLE
    OUT (C), A

    NEXTREG NR_COPPER_CONTROL_H62, SP_COP_STOP
    NEXTREG NR_COPPER_ADDR_LSB_H61, 0
    CALL SpCopperUpload
    NEXTREG NR_COPPER_CONTROL_H62, SP_COP_RUN
    RET

;----------------------------------------------------------;
;                       SplashFrame                        ;
;----------------------------------------------------------;
; Waits for the raster below the bars, moves the bars and uploads the list (the Copper is past
; it then), and draws the scroller (Layer 2 is not drawn there until line 192).
SplashFrame:
    LD BC, PORT_REG_SELECT_H243B
    LD A, NR_VIDEO_LINE_LSB_H1F
    OUT (C), A
    INC B
.leave
    IN A, (C)
    CP SP_BAR_UPDATE_LINE
    JR Z, .leave
.wait
    IN A, (C)
    CP SP_BAR_UPDATE_LINE
    JR NZ, .wait

    LD HL, spBarBuffer                          ; Background: black.
    LD B, SP_BAR_LINES
.clear
    LD (HL), 0
    INC HL
    DJNZ .clear

    LD HL, spBarFrame
    INC (HL)
    LD IX, spBarList
    LD B, SP_BAR_COUNT
.bar
    PUSH BC
    LD A, (spBarFrame)
    ADD A, (IX+0)                               ; Phase of the bar.
    AND 63
    LD HL, spBarSine
    ADD HL, A
    LD A, (HL)
    LD DE, spBarBuffer
    ADD DE, A
    LD L, (IX+1)
    LD H, (IX+2)
    LD BC, SP_BAR_HEIGHT
    LDIR
    LD DE, 3
    ADD IX, DE
    POP BC
    DJNZ .bar

    LD HL, spBarBuffer                          ; Into the list.
    LD IX, spCopper
    LD DE, SP_BAR_ENTRY
    LD B, SP_BAR_LINES
.copy
    LD A, (HL)
    LD (IX+SP_BAR_COLOUR), A
    INC HL
    ADD IX, DE
    DJNZ .copy

    NEXTREG NR_COPPER_ADDR_LSB_H61, 0
    NEXTREG NR_COPPER_CONTROL_H62, SP_COP_RUN
    CALL SpCopperUpload
    JP SpScroller

; Writes spCopper to the Copper at its write index, with the zxnDMA (memory to port $253B with
; NR $60 selected). Changes A, BC, HL.
SpCopperUpload:
    LD BC, PORT_REG_SELECT_H243B
    LD A, NR_COPPER_DATA_H60
    OUT (C), A
    LD HL, spDmaCopper
    LD B, SP_DMA_COPPER_SIZE
    LD C, SP_DMA_PORT
    OTIR                                        ; The CPU waits until the transfer is done.
    RET

spDmaCopper:
    DB %1'00000'11                              ; WR6: disable.
    DB %1'10000'11                              ; WR6: reset.
    DB %0'11'11'1'01                            ; WR0: A to B, port A address and length follow.
    DW spCopper
    DW SP_COPPER_SIZE
    DB %0'0'01'0'100                            ; WR1: A is memory, incrementing.
    DB %0'0'10'1'000                            ; WR2: B is I/O, fixed.
    DB %1'01'0'11'01                            ; WR4: continuous, port B address follows.
    DW PORT_REG_SELECT_H243B + $0100            ; Port $253B: register value.
    DB %10'0'0'0010                             ; WR5: stop at the end of the block.
    DB %1'10011'11                              ; WR6: load the addresses.
    DB %1'00001'11                              ; WR6: enable.
SP_DMA_COPPER_SIZE      = $ - spDmaCopper

;----------------------------------------------------------;
;                        SpScroller                        ;
;----------------------------------------------------------;
; The text moves 2 pixels (one font column, a new one comes in at the right), the wave moves,
; and all 320 columns of lines 224-255 of Layer 2 are drawn again.
SpScroller:
    LD A, (spL2Head)                            ; Leftmost font column in the ring.
    INC A
    LD (spL2Head), A
    ADD A, SP_L2_FONT_COLUMNS - 1
    LD HL, spL2Ring
    ADD HL, A
    PUSH HL
    CALL .fontColumn
    POP HL
    LD (HL), C

    LD A, (spL2Wave)
    ADD A, 4
    LD (spL2Wave), A
    LD D, A                                     ; D: wave position of the column.
    LD A, (spL2Head)
    LD E, A                                     ; E: font column in the ring.
    LD A, SP_L2_PAGE
.page
    NEXTREG NR_MMU5_H55, A
    PUSH AF
    LD H, WINDOW5 >> 8                          ; Column in the page.
    LD B, 16                                    ; Pairs of columns (one font column each).
.pair
    PUSH HL
    LD HL, spL2Ring
    LD A, E
    ADD HL, A
    LD C, (HL)
    POP HL
    INC E
    CALL .column
    INC H
    INC D
    CALL .column
    INC H
    INC D
    DJNZ .pair
    POP AF
    INC A
    CP SP_L2_PAGE + SP_L2_PAGES
    JR NZ, .page
    RET

; Column H of the page: the font column C (bit 7 = top row) at the height of the wave, each row
; twice, a shadow line below the set rows. Empty rows are written too (transparent), and one
; line above and below: the wave moves a column by one line per frame at most, so that clears
; the last frame's text without clearing the whole column.
.column
    LD A, D                                     ; Wave step every 4 columns: 256 pixels long.
    RRCA
    RRCA
    AND 63
    PUSH HL
    LD HL, spL2Sine
    ADD HL, A
    LD A, (HL)
    POP HL
    ADD A, SP_L2_TEXT_Y - 1
    LD L, A
    XOR A
    LD (HL), A                                  ; Line above.
    INC L
    DUP 8, fontRow
    RLC C                                       ; 8 rotations: C as before.
    JR NC, $ + 12
    LD (HL), SP_L2C_CHROME + 2 * fontRow
    INC L
    LD (HL), SP_L2C_CHROME + 2 * fontRow + 1
    INC L
    LD A, SP_L2C_SHADOW                         ; For the next line if it is empty.
    JR $ + 7
    LD (HL), A                                  ; Shadow or transparent.
    INC L
    XOR A
    LD (HL), A
    INC L
    EDUP
    LD (HL), A                                  ; Shadow or transparent, and the line below.
    INC L
    LD (HL), 0
    RET

; C = the next font column of the text (bit 7 = top row), bold.
.fontColumn
    LD A, (spL2Char)
    LD HL, spL2Text
    ADD HL, A
    LD A, (HL)
    OR A
    JR NZ, .char
    XOR A                                       ; End: from the start again.
    LD (spL2Char), A
    LD A, (spL2Text)
.char
    LD L, A                                     ; DE = font of the character.
    LD H, 0
    ADD HL, HL
    ADD HL, HL
    ADD HL, HL
    LD DE, ROM_FONT - $100
    ADD HL, DE
    EX DE, HL
    LD A, (spL2Bit)                             ; B = mask of the pixel column.
    LD B, A
    INC B
    XOR A
    SCF
.mask
    RRA
    DJNZ .mask
    LD B, A
    LD C, 0
    LD L, 8
.row
    LD A, (DE)                                  ; Bold: byte OR byte >> 1.
    LD H, A
    SRL A
    OR H
    AND B
    ADD A, $FF                                  ; Carry = the pixel.
    RL C
    INC DE
    DEC L
    JR NZ, .row
    LD HL, spL2Bit                              ; Next pixel column, next character.
    INC (HL)
    LD A, (HL)
    CP 8
    RET C
    LD (HL), 0
    LD HL, spL2Char
    INC (HL)
    RET

spL2Text:   DB "ZX SPECTRUM NEXT PATCH BY MIKLAS          ", 0
spL2Char:   DB 0                                ; Character coming in.
spL2Bit:    DB 0                                ; ... and its pixel column (0 = left).
spL2Head:   DB 0
spL2Wave:   DB 0

; Top line of the letters in lines 224-255 (0-14: 16 lines and the shadow fit), 64 steps.
spL2Sine:
    DB 7, 8, 9, 9, 10, 11, 11, 12, 12, 13, 13, 14, 14, 14, 14, 14
    DB 14, 14, 14, 14, 14, 14, 13, 13, 12, 12, 11, 11, 10, 9, 9, 8
    DB 7, 6, 5, 5, 4, 3, 3, 2, 2, 1, 1, 0, 0, 0, 0, 0
    DB 0, 0, 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 5, 5, 6

; First Layer 2 palette (RRRGGGBB).
spL2Palette:
    DB SP_L2_TRANSPARENT                        ; 0: transparent (NR $14).
    DB %000'000'01                              ; Shadow.
    ; Chrome, letter rows 0-15: white, blue, dark horizon, brown, orange, yellow, white.
    DB %111'111'11, %110'111'11, %101'110'11, %011'101'11, %010'100'11, %001'011'11, %000'010'10, %000'001'01
    DB %011'001'00, %101'010'00, %110'011'00, %111'100'00, %111'101'00, %111'110'01, %111'111'10, %111'111'11
SP_L2_PALETTE_SIZE      = $ - spL2Palette

spBarFrame:     DB 0
spBarBuffer:    DS SP_BAR_LINES
; Bars, drawn in this order: phase, colours.
spBarList:
    DB 0
    DW spBarMagenta
    DB 8
    DW spBarCyan
    DB 16
    DW spBarYellow
    DB 24
    DW spBarRed
spBarSine:                                      ; Bar top line in the area (0-23), 64 steps.
    DB 12, 12, 14, 15, 16, 17, 18, 19, 19, 21, 21, 22, 22, 22, 23, 23
    DB 23, 23, 23, 22, 22, 22, 21, 21, 19, 19, 18, 17, 16, 15, 14, 12
    DB 12, 11, 9, 8, 7, 6, 5, 4, 4, 2, 2, 1, 1, 1, 0, 0
    DB 0, 0, 0, 1, 1, 1, 2, 2, 4, 4, 5, 6, 7, 8, 9, 11
spBarRed:
    DB %010'000'00, %011'000'00, %101'000'00, %111'001'00, %111'011'01, %111'001'00, %101'000'00, %011'000'00, %010'000'00
spBarYellow:
    DB %010'001'00, %011'011'00, %101'100'00, %111'110'00, %111'111'01, %111'110'00, %101'100'00, %011'011'00, %010'001'00
spBarCyan:
    DB %000'001'01, %000'011'01, %000'100'10, %001'110'11, %011'111'11, %001'110'11, %000'100'10, %000'011'01, %000'001'01
spBarMagenta:
    DB %010'000'01, %011'000'01, %101'000'10, %111'001'11, %111'011'11, %111'001'11, %101'000'10, %011'000'01, %010'000'01

; Copper list: border colour per line (set by SplashFrame), then black again.
spCopper:
    DUP SP_BAR_LINES, barLine
    SP_COP_WAIT SP_BAR_TOP + barLine
    SP_COP_COLOUR SP_PAL_BORDER, 0
    EDUP
    SP_COP_WAIT SP_BAR_TOP + SP_BAR_LINES
    SP_COP_COLOUR SP_PAL_BORDER, 0
    DB $FF, $FF                                 ; HALT.
SP_COPPER_SIZE = $ - spCopper

spL2Ring:   DS 256, 0                           ; Font columns of the text (ring).
