;----------------------------------------------------------;
;        Loading screen of the tape edition: Layer 2       ;
;----------------------------------------------------------;
; Layer 2 in 320x256 (covers the border) over the ULA screen, while NxSplashShow runs: a
; scroller "ZX SPECTRUM NEXT PATCH BY MIKLAS" in the border below the screen, in front of the
; raster bars: bold ROM font at double size (16x16), a chrome gradient in every letter, a drop
; shadow, and a long sine wave (256 pixels) with its own height per pixel column. Layer 2 keeps
; 320x256 column by column (one column = 256 bytes), so a column of a letter is a few bytes in
; a row.
; Layer 2 uses banks 11-15 (the stars keep 8-10) and the second Layer 2 palette (the stars keep
; the first). NxSplashL2Off puts back what the stars set up. MMU slot 0 maps Layer 2 while it is
; drawn, then the ROM again (the font is read from slot 1). Interrupts are off.

NX_L2S_BANK             = 11                    ; 16K banks 11-15: 320x256.
NX_L2S_PAGE             = NX_L2S_BANK * 2       ; Its first 8K page; one page = 32 columns.
NX_L2S_PAGES            = 10
NX_L2S_CONTROL          = %00'01'0000           ; NR $70: 320x256, 8-bit.
NX_SPLASH_PAL_CTRL      = %0'000'0'1'0'0        ; NR $43: edit the ULA palette (Copper), show
                                                ; the second Layer 2 palette.
NX_LAYERS_SLU           = %11100011             ; NR $15 bits 4-2 = 0: sprites, Layer 2, ULA.

NX_L2C_SHADOW           = 1                     ; Layer 2 palette: 0 transparent (NR $14 = 0).
NX_L2C_CHROME           = 2                     ; 16 colours, letter rows 0-15.

NX_L2_TEXT_Y            = 224                   ; Layer 2 line of screen line 192 (border).
NX_L2_FONT_COLUMNS      = 161                   ; Font columns on 320 pixels (2 pixels each), +1.

;----------------------------------------------------------;
;                      NxSplashL2On                        ;
;----------------------------------------------------------;
; Layer 2 cleared and on over the ULA, palette. Ends with NR $43 = NX_SPLASH_PAL_CTRL.
NxSplashL2On:
    LD BC, PORT_REG_SELECT_H243B                ; Keep NR $15.
    LD A, NR_SPR_LAYERS_H15
    OUT (C), A
    INC B
    IN A, (C)
    LD (nxL2Layers), A
    AND NX_LAYERS_SLU
    NEXTREG NR_SPR_LAYERS_H15, A
    NEXTREG NR_LAYER2_BANK_H12, NX_L2S_BANK
    NEXTREG NR_LAYER2_CONTROL_H70, NX_L2S_CONTROL
    NEXTREG NR_CLIP_CONTROL_H1C, %00000001
    NEXTREG NR_CLIP_LAYER2_H18, 0               ; X in 2-pixel units: all 320x256.
    NEXTREG NR_CLIP_LAYER2_H18, 159
    NEXTREG NR_CLIP_LAYER2_H18, 0
    NEXTREG NR_CLIP_LAYER2_H18, 255

    LD A, NX_L2S_PAGE                           ; Clear (transparent).
.page
    NEXTREG NR_MMU0_H50, A
    LD HL, 0
    LD DE, 1
    LD BC, $1FFF
    LD (HL), L
    LDIR
    INC A
    CP NX_L2S_PAGE + NX_L2S_PAGES
    JR NZ, .page

    NEXTREG NR_PALETTE_CONTROL_H43, %0'101'0'1'0'0 ; Edit the second Layer 2 palette.
    NEXTREG NR_PALETTE_INDEX_H40, 0
    LD HL, nxL2Palette
    LD B, NX_L2_PALETTE_SIZE
.colour
    LD A, (HL)
    NEXTREG NR_PALETTE_VALUE_H41, A
    INC HL
    DJNZ .colour
    NEXTREG NR_PALETTE_CONTROL_H43, NX_SPLASH_PAL_CTRL

    NEXTREG NR_MMU0_H50, NX_MMU0_ROM
    LD BC, PORT_LAYER2_H123B
    LD A, NX_L2_VISIBLE
    OUT (C), A
    RET

;----------------------------------------------------------;
;                      NxSplashL2Off                       ;
;----------------------------------------------------------;
; Layer 2 as NxStarsInit set it up, NR $15 back.
NxSplashL2Off:
    NEXTREG NR_LAYER2_BANK_H12, NX_L2_BANK
    NEXTREG NR_LAYER2_CONTROL_H70, 0
    NEXTREG NR_CLIP_CONTROL_H1C, %00000001
    NEXTREG NR_CLIP_LAYER2_H18, 0
    NEXTREG NR_CLIP_LAYER2_H18, 255
    NEXTREG NR_CLIP_LAYER2_H18, NX_STAR_TOP
    NEXTREG NR_CLIP_LAYER2_H18, 191
    LD A, (nxL2Layers)
    NEXTREG NR_SPR_LAYERS_H15, A
    LD A, (nxStarsOn)
    ADD A, A                                    ; NX_L2_VISIBLE or 0.
    LD BC, PORT_LAYER2_H123B
    OUT (C), A
    RET

;----------------------------------------------------------;
;                       NxL2Scroller                       ;
;----------------------------------------------------------;
; Every frame, while the border below the screen is not drawn: the text moves 2 pixels (one
; font column, a new one comes in at the right), the wave moves, and all 320 columns of lines
; 192-223 are drawn again.
NxL2Scroller:
    LD A, (nxL2Head)                            ; Leftmost font column in the ring.
    INC A
    LD (nxL2Head), A
    ADD A, NX_L2_FONT_COLUMNS - 1
    LD HL, nxL2Ring
    ADD HL, A
    PUSH HL
    CALL .fontColumn
    POP HL
    LD (HL), C

    LD A, (nxL2Wave)
    ADD A, 4
    LD (nxL2Wave), A
    LD D, A                                     ; D: wave position of the column.
    LD A, (nxL2Head)
    LD E, A                                     ; E: font column in the ring.
    LD A, NX_L2S_PAGE
.page
    NEXTREG NR_MMU0_H50, A
    PUSH AF
    LD H, 0                                     ; Column in the page.
    LD B, 16                                    ; Pairs of columns (one font column each).
.pair
    PUSH HL
    LD HL, nxL2Ring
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
    CP NX_L2S_PAGE + NX_L2S_PAGES
    JR NZ, .page
    NEXTREG NR_MMU0_H50, NX_MMU0_ROM
    RET

; Column H of the page: the font column C (bit 7 = top row) at the height of the wave, each row
; twice, a shadow line below the set rows. Empty rows are written too (0), and one line above
; and below: the wave moves a column by one line per frame at most, so that clears the last
; frame's text without clearing the whole column.
.column
    LD A, D                                     ; Wave step every 4 columns: 256 pixels long.
    RRCA
    RRCA
    AND 63
    PUSH HL
    LD HL, nxL2Sine
    ADD HL, A
    LD A, (HL)
    POP HL
    ADD A, NX_L2_TEXT_Y - 1
    LD L, A
    XOR A
    LD (HL), A                                  ; Line above.
    INC L
    DUP 8, fontRow
    RLC C                                       ; 8 rotations: C as before.
    JR NC, $ + 12
    LD (HL), NX_L2C_CHROME + 2 * fontRow
    INC L
    LD (HL), NX_L2C_CHROME + 2 * fontRow + 1
    INC L
    LD A, NX_L2C_SHADOW                         ; For the next line if it is empty.
    JR $ + 7
    LD (HL), A                                  ; Shadow or 0.
    INC L
    XOR A
    LD (HL), A
    INC L
    EDUP
    LD (HL), A                                  ; Shadow or 0, and the line below.
    INC L
    LD (HL), 0
    RET

; C = the next font column of the text (bit 7 = top row), bold.
.fontColumn
    LD A, (nxL2Char)
    LD HL, nxL2Text
    ADD HL, A
    LD A, (HL)
    OR A
    JR NZ, .char
    XOR A                                       ; End: from the start again.
    LD (nxL2Char), A
    LD A, (nxL2Text)
.char
    LD L, A                                     ; DE = font of the character.
    LD H, 0
    ADD HL, HL
    ADD HL, HL
    ADD HL, HL
    LD DE, NX_ROM_FONT - $100
    ADD HL, DE
    EX DE, HL
    LD A, (nxL2Bit)                             ; B = mask of the pixel column.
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
    LD HL, nxL2Bit                              ; Next pixel column, next character.
    INC (HL)
    LD A, (HL)
    CP 8
    RET C
    LD (HL), 0
    LD HL, nxL2Char
    INC (HL)
    RET

nxL2Text:   DB "ZX SPECTRUM NEXT PATCH BY MIKLAS          ", 0
nxL2Char:   DB 0                                ; Character coming in.
nxL2Bit:    DB 0                                ; ... and its pixel column (0 = left).
nxL2Head:   DB 0
nxL2Wave:   DB 0
nxL2Layers: DB 0                                ; NR $15 before.

; Top line of the letters in lines 192-223 (0-14: 16 lines and the shadow fit), 64 steps.
nxL2Sine:
    DB 7, 8, 9, 9, 10, 11, 11, 12, 12, 13, 13, 14, 14, 14, 14, 14
    DB 14, 14, 14, 14, 14, 14, 13, 13, 12, 12, 11, 11, 10, 9, 9, 8
    DB 7, 6, 5, 5, 4, 3, 3, 2, 2, 1, 1, 0, 0, 0, 0, 0
    DB 0, 0, 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 5, 5, 6

; Second Layer 2 palette (RRRGGGBB).
nxL2Palette:
    DB %000'000'00                              ; 0: transparent.
    DB %000'000'01                              ; Shadow.
    ; Chrome, letter rows 0-15: white, blue, dark horizon, brown, orange, yellow, white.
    DB %111'111'11, %110'111'11, %101'110'11, %011'101'11, %010'100'11, %001'011'11, %000'010'10, %000'001'01
    DB %011'001'00, %101'010'00, %110'011'00, %111'100'00, %111'101'00, %111'110'01, %111'111'10, %111'111'11
NX_L2_PALETTE_SIZE      = $ - nxL2Palette

nxL2Ring:   DS 256, 0                           ; Font columns of the text (ring).
