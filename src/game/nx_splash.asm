;----------------------------------------------------------;
;           Loading screen of the tape edition (Next)      ;
;----------------------------------------------------------;
; The patch copies the loading screen of the tape file to nxSplash. NxSplashShow shows it until
; a key is pressed, with two changes:
;  - "JETPAC IS LOADING." becomes "PRESS ANY KEY" (bold ROM font, black on the yellow strip,
;    flashing like the original text).
;  - The Copper changes ULA palette entries line by line: colour gradients on the yellow
;    frame, the JETPAC logo, the mountains and the Ultimate logo. The pixels and attributes
;    stay the original ones.
;  - Raster bars bounce up and down at the bottom, over the grey bar and the border below the
;    screen: the Copper sets the grey (paper white) and the border (paper black) entries line
;    by line, and every frame the CPU draws the bars into that part of the list and uploads it
;    while the raster is below the bars.
;  - The figure on the right was bright white like the stars and the Ultimate frame. Its cells
;    get ink 7 (white, not bright, not used by the screen), which the Copper sets line by line
;    to a chrome gradient.
;  - Layer 2 (320x256, over the ULA screen, nx_splash_l2.asm): a scroller "ZX SPECTRUM NEXT
;    PATCH BY MIKLAS" in the border below the screen, in front of the raster bars.
;  - The jet exhaust (red and yellow, alone on these colours below line 112) flows: the Copper
;    sets both colours in 4-line bands, and every frame the CPU moves the fire colours down.
; Then it stops the Copper, puts back the default ULA palette and NR $43, and Layer 2 as the
; stars use it.

NR_PALETTE_VALUE_H41    = $41
NR_COPPER_DATA_H60      = $60
NR_COPPER_ADDR_LSB_H61  = $61
NR_COPPER_CONTROL_H62   = $62                   ; Bits 7-6: mode, bits 2-0: address MSB.
NX_COP_STOP             = %00'000'000
NX_COP_RUN              = %11'000'000           ; Start at 0, restart in every vertical blank.
NX_COP_H                = 36                    ; WAIT position (8 pixels): end of the right border
                                                ; (not visible), before the left border of the next
                                                ; line (52-55). ZEsarUX misses some WAITs at 40.

NX_PAL_RED              = 10                    ; ULA palette: bright ink colours.
NX_PAL_MAGENTA          = 11
NX_PAL_GREEN            = 12
NX_PAL_CYAN             = 13
NX_PAL_YELLOW           = 14
NX_PAL_GREY             = 16 + 7                ; Paper white (not bright): the grey bar.
NX_PAL_BORDER           = 16                    ; Paper black: the border.
NX_PAL_FIGURE           = 7                     ; Ink white (not bright): the figure.

NX_FIGURE_ATTR_OLD      = %01'000'111           ; Bright white on black.
NX_FIGURE_ATTR_NEW      = %00'000'111           ; White on black.

NX_FIRE_BANDS           = 16                    ; Exhaust: lines 112-175, 4 lines each.

NX_BAR_TOP              = 176                   ; Raster bars: the grey bar and the border below.
NX_BAR_LINES            = 48
NX_BAR_HEIGHT           = 9
NX_BAR_COUNT            = 4
NX_BAR_UPDATE_LINE      = NX_BAR_TOP + NX_BAR_LINES ; Below the bars: update the list.
NX_BAR_ENTRY            = 10                    ; Copper bytes per line: WAIT, two colours.
NX_BAR_GREY             = 5                     ; Offsets of the colours in the entry.
NX_BAR_BORDER           = 9

NX_SPLASH_STRIP         = $4000 + 6 * 32        ; Character row 6: the yellow strip with the text.
NX_SPLASH_STRIP_FROM    = 4                     ; Columns cleared to yellow (pixels set).
NX_SPLASH_STRIP_TO      = 27
NX_SPLASH_TEXT_COLUMN   = 9

    ; Colours change at the end of the line before (in the right border).
    MACRO NX_COP_WAIT line
    DB $80 | (NX_COP_H << 1) | (((line) - 1) >> 8), ((line) - 1) & $FF
    ENDM

    MACRO NX_COP_COLOUR index, colour
    DB NR_PALETTE_INDEX_H40, index, NR_PALETTE_VALUE_H41, colour
    ENDM

;----------------------------------------------------------;
;                       NxSplashShow                       ;
;----------------------------------------------------------;
; Shows nxSplash until a key is pressed. Interrupts are off.
NxSplashShow:
    LD HL, nxSplash
    LD DE, $4000
    LD BC, $1B00
    LDIR
    XOR A
    OUT ($FE), A                                ; Border black.
    CALL NxSplashText
    CALL NxSplashFigure

    ; Copper list: stop, upload, start. Palette edits (NR $40/$41) go to the first ULA palette.
    LD BC, PORT_REG_SELECT_H243B                ; Keep NR $43.
    LD A, NR_PALETTE_CONTROL_H43
    OUT (C), A
    INC B
    IN A, (C)
    LD (nxSplashPalCtrl), A
    CALL NxSplashL2On                           ; Leaves NR $43 = NX_SPLASH_PAL_CTRL.
    NEXTREG NR_COPPER_CONTROL_H62, NX_COP_STOP
    NEXTREG NR_COPPER_ADDR_LSB_H61, 0
    LD BC, PORT_REG_SELECT_H243B
    LD A, NR_COPPER_DATA_H60
    OUT (C), A
    INC B
    LD HL, nxSplashCopper
    LD DE, NX_SPLASH_COPPER_SIZE
    CALL NxCopperUpload
    NEXTREG NR_COPPER_CONTROL_H62, NX_COP_RUN

.frame
    CALL NxSplashBars
    XOR A
    IN A, ($FE)                                 ; Until a key is pressed (A = 0: all rows).
    CPL
    AND $1F
    JR Z, .frame

    NEXTREG NR_COPPER_CONTROL_H62, NX_COP_STOP
    LD HL, nxSplashDefaults                     ; Default colours back.
.restore
    LD A, (HL)
    OR A
    JR Z, .restored
    NEXTREG NR_PALETTE_INDEX_H40, A
    INC HL
    LD A, (HL)
    NEXTREG NR_PALETTE_VALUE_H41, A
    INC HL
    JR .restore
.restored
    LD A, (nxSplashPalCtrl)
    NEXTREG NR_PALETTE_CONTROL_H43, A
    JP NxSplashL2Off

; Writes DE bytes from HL to the Copper at its write index, with the zxnDMA (memory to port
; $253B with NR $60 selected). A loop of OUTs took 20 lines for the bars, ending just before the
; vertical blank, where the Copper restarts and could run a half-written list. Changes A, BC, HL.
NxCopperUpload:
    LD (nxDmaSource), HL
    LD (nxDmaLength), DE
    LD BC, PORT_REG_SELECT_H243B
    LD A, NR_COPPER_DATA_H60
    OUT (C), A
    LD HL, nxDmaCopper
    LD B, NX_DMA_COPPER_SIZE
    LD C, NX_DMA_PORT
    OTIR                                        ; The CPU waits until the transfer is done.
    RET

NX_DMA_PORT             = $6B
nxDmaCopper:
    DB %1'00000'11                              ; WR6: disable.
    DB %1'10000'11                              ; WR6: reset.
    DB %0'11'11'1'01                            ; WR0: A to B, port A address and length follow.
nxDmaSource:    DW 0
nxDmaLength:    DW 0
    DB %0'0'01'0'100                            ; WR1: A is memory, incrementing.
    DB %0'0'10'1'000                            ; WR2: B is I/O, fixed.
    DB %1'01'0'11'01                            ; WR4: continuous, port B address follows.
    DW PORT_REG_SELECT_H243B + $0100            ; Port $253B: register value.
    DB %10'0'0'0010                             ; WR5: stop at the end of the block.
    DB %1'10011'11                              ; WR6: load the addresses.
    DB %1'00001'11                              ; WR6: enable.
NX_DMA_COPPER_SIZE      = $ - nxDmaCopper

; Waits for the raster below the bars, moves them and uploads the bar part of the list. The
; Copper is past it then and only the colours change.
NxSplashBars:
    LD BC, PORT_REG_SELECT_H243B
    LD A, NR_VIDEO_LINE_LSB_H1F
    OUT (C), A
    INC B
.leave
    IN A, (C)
    CP NX_BAR_UPDATE_LINE
    JR Z, .leave
.wait
    IN A, (C)
    CP NX_BAR_UPDATE_LINE
    JR NZ, .wait

    LD HL, nxBarBuffer                          ; Background: black.
    LD B, NX_BAR_LINES
.clear
    LD (HL), 0
    INC HL
    DJNZ .clear

    LD HL, nxBarFrame
    INC (HL)
    LD IX, nxBarList
    LD B, NX_BAR_COUNT
.bar
    PUSH BC
    LD A, (nxBarFrame)
    ADD A, (IX+0)                               ; Phase of the bar.
    AND 63
    LD HL, nxBarSine
    ADD HL, A
    LD A, (HL)
    LD DE, nxBarBuffer
    ADD DE, A
    LD L, (IX+1)
    LD H, (IX+2)
    LD BC, NX_BAR_HEIGHT
    LDIR
    LD DE, 3
    ADD IX, DE
    POP BC
    DJNZ .bar

    LD HL, nxBarBuffer                          ; Into the list.
    LD IX, nxSplashBars
    LD DE, NX_BAR_ENTRY
    LD B, NX_BAR_LINES
.copy
    LD A, (HL)
    LD (IX+NX_BAR_GREY), A
    LD (IX+NX_BAR_BORDER), A
    INC HL
    ADD IX, DE
    DJNZ .copy

    CALL NxSplashFire
    NEXTREG NR_COPPER_ADDR_LSB_H61, (nxSplashAnim - nxSplashCopper) & $FF
    NEXTREG NR_COPPER_CONTROL_H62, NX_COP_RUN | ((nxSplashAnim - nxSplashCopper) >> 8)
    LD HL, nxSplashAnim                         ; Exhaust bands and bars.
    LD DE, nxSplashBars + NX_BAR_LINES * NX_BAR_ENTRY - nxSplashAnim
    CALL NxCopperUpload
    JP NxL2Scroller                             ; Layer 2 is not drawn there until line 192.

; The figure's cells (rows 8-21 on the right) get their own ink: NX_FIGURE_ATTR_OLD becomes
; NX_FIGURE_ATTR_NEW. Stars and the Ultimate frame keep bright white.
NxSplashFigure:
    LD HL, nxFigureCells
.area
    LD A, (HL)                                  ; Rows, 0 = end.
    OR A
    RET Z
    LD B, A
    INC HL
    LD E, (HL)                                  ; Attribute address of the first cell.
    INC HL
    LD D, (HL)
    INC HL
    LD C, (HL)                                  ; Columns.
    INC HL
.row
    PUSH BC
    PUSH DE
    LD B, C
.cell
    LD A, (DE)
    CP NX_FIGURE_ATTR_OLD
    JR NZ, .next
    LD A, NX_FIGURE_ATTR_NEW
    LD (DE), A
.next
    INC DE
    DJNZ .cell
    POP DE
    LD A, 32
    ADD DE, A
    POP BC
    DJNZ .row
    JR .area

; Exhaust colours of the frame: band i gets fire colour (frame / 2 - i) & 7, so the colours move
; down 2 lines per frame.
NxSplashFire:
    LD A, (nxBarFrame)
    SRL A
    LD C, A
    LD HL, nxFireBands
    LD B, NX_FIRE_BANDS
.band
    PUSH BC
    LD E, (HL)
    INC HL
    LD D, (HL)
    INC HL
    PUSH HL
    PUSH DE
    POP IX
    LD A, C                                     ; frame / 2 - (16 - B) = frame / 2 + B (mod 8).
    ADD A, B
    AND 7
    ADD A, A
    LD HL, nxFireColours
    ADD HL, A
    LD A, (HL)
    LD (IX+3), A                                ; Red (NR $41 value of the first MOVE pair).
    INC HL
    LD A, (HL)
    LD (IX+7), A                                ; Yellow.
    POP HL
    POP BC
    DJNZ .band
    RET

; "JETPAC IS LOADING." -> "PRESS ANY KEY": pixel lines 1-7 of the strip set (yellow), then the
; text as cleared pixels.
NxSplashText:
    LD HL, NX_SPLASH_STRIP + $100 + NX_SPLASH_STRIP_FROM
    LD C, 7
.line
    PUSH HL
    LD B, NX_SPLASH_STRIP_TO - NX_SPLASH_STRIP_FROM + 1
.byte
    LD (HL), $FF
    INC L
    DJNZ .byte
    POP HL
    INC H
    DEC C
    JR NZ, .line

    LD DE, NX_SPLASH_STRIP + NX_SPLASH_TEXT_COLUMN
    LD HL, nxSplashText
.char
    LD A, (HL)
    OR A
    RET Z
    PUSH HL
    PUSH DE
    LD L, A                                     ; HL = ROM font + 8 * (char - 32) + 1.
    LD H, 0
    ADD HL, HL
    ADD HL, HL
    ADD HL, HL
    LD BC, NX_ROM_FONT - $100 + 1
    ADD HL, BC
    INC D                                       ; From pixel line 1.
    LD B, 7
.charLine
    LD A, (HL)
    LD C, A
    SRL A                                       ; Bold.
    OR C
    CPL
    LD (DE), A
    INC HL
    INC D
    DJNZ .charLine
    POP DE
    POP HL
    INC HL
    INC E
    JR .char

nxSplashText:       DB "PRESS ANY KEY", 0
nxSplashPalCtrl:    DB 0

; Index, default colour (Next ULA palette); 0 ends the list.
nxSplashDefaults:
    DB NX_PAL_RED, %111'000'00
    DB NX_PAL_MAGENTA, %111'001'11
    DB NX_PAL_GREEN, %000'111'00
    DB NX_PAL_CYAN, %000'111'11
    DB NX_PAL_YELLOW, %111'111'00
    DB NX_PAL_GREY, %101'101'10
    DB NX_PAL_BORDER, %000'000'00
    DB NX_PAL_FIGURE, %101'101'10
    DB 0

; Figure areas: rows, attribute address, columns.
nxFigureCells:
    DB 2 : DW $5800 + 8 * 32 + 16 : DB 12        ; Helmet: rows 8-9, columns 16-27 (stars next to it).
    DB 6 : DW $5800 + 10 * 32 + 16 : DB 13       ; Body: rows 10-15, columns 16-28.
    DB 6 : DW $5800 + 16 * 32 + 18 : DB 11       ; Legs: rows 16-21, columns 18-28 (Ultimate frame left).
    DB 0
nxFireBands:
    DW nxFireBand0, nxFireBand1, nxFireBand2, nxFireBand3, nxFireBand4, nxFireBand5
    DW nxFireBand6, nxFireBand7, nxFireBand8, nxFireBand9, nxFireBand10, nxFireBand11
    DW nxFireBand12, nxFireBand13, nxFireBand14, nxFireBand15
; Exhaust colours (RRRGGGBB): red, yellow, from hot to cool and back.
nxFireColours:
    DB %111'011'00, %111'111'10
    DB %111'010'00, %111'111'00
    DB %111'001'00, %111'110'00
    DB %111'000'00, %111'101'00
    DB %110'000'00, %111'100'00
    DB %101'000'00, %111'101'00
    DB %110'000'00, %111'110'00
    DB %111'001'00, %111'111'01

nxBarFrame:     DB 0
nxBarBuffer:    DS NX_BAR_LINES
; Bars, drawn in this order: phase, colours.
nxBarList:
    DB 0
    DW nxBarMagenta
    DB 8
    DW nxBarCyan
    DB 16
    DW nxBarYellow
    DB 24
    DW nxBarRed
nxBarSine:                                      ; Bar top line in the area, 64 steps.
    DB 20, 21, 23, 25, 27, 29, 30, 32, 33, 35, 36, 37, 38, 38, 39, 39
    DB 39, 39, 39, 38, 38, 37, 36, 35, 33, 32, 30, 29, 27, 25, 23, 21
    DB 20, 18, 16, 14, 12, 10, 9, 7, 6, 4, 3, 2, 1, 1, 0, 0
    DB 0, 0, 0, 1, 1, 2, 3, 4, 6, 7, 9, 10, 12, 14, 16, 18
nxBarRed:
    DB %010'000'00, %011'000'00, %101'000'00, %111'001'00, %111'011'01, %111'001'00, %101'000'00, %011'000'00, %010'000'00
nxBarYellow:
    DB %010'001'00, %011'011'00, %101'100'00, %111'110'00, %111'111'01, %111'110'00, %101'100'00, %011'011'00, %010'001'00
nxBarCyan:
    DB %000'001'01, %000'011'01, %000'100'10, %001'110'11, %011'111'11, %001'110'11, %000'100'10, %000'011'01, %000'001'01
nxBarMagenta:
    DB %010'000'01, %011'000'01, %101'000'10, %111'001'11, %111'011'11, %111'001'11, %101'000'10, %011'000'01, %010'000'01


; The gradients. The list ends each one with the default colour. Colours: RRRGGGBB.
nxSplashCopper:
    ; Line 0: set at the restart in the vertical blank.
    NX_COP_COLOUR NX_PAL_YELLOW, %111'111'10
    NX_COP_WAIT 8
    NX_COP_COLOUR NX_PAL_YELLOW, %111'111'01
    NX_COP_COLOUR NX_PAL_CYAN, %111'111'11
    NX_COP_WAIT 10
    NX_COP_COLOUR NX_PAL_CYAN, %110'111'11
    NX_COP_WAIT 12
    NX_COP_COLOUR NX_PAL_CYAN, %101'111'11
    NX_COP_WAIT 14
    NX_COP_COLOUR NX_PAL_CYAN, %100'111'11
    NX_COP_WAIT 16
    NX_COP_COLOUR NX_PAL_YELLOW, %111'111'00
    NX_COP_COLOUR NX_PAL_CYAN, %011'111'11
    NX_COP_WAIT 18
    NX_COP_COLOUR NX_PAL_CYAN, %010'111'11
    NX_COP_WAIT 20
    NX_COP_COLOUR NX_PAL_CYAN, %001'111'11
    NX_COP_WAIT 22
    NX_COP_COLOUR NX_PAL_CYAN, %000'111'11
    NX_COP_WAIT 24
    NX_COP_COLOUR NX_PAL_YELLOW, %111'110'00
    NX_COP_COLOUR NX_PAL_RED, %111'110'00
    NX_COP_WAIT 27
    NX_COP_COLOUR NX_PAL_RED, %111'101'00
    NX_COP_WAIT 30
    NX_COP_COLOUR NX_PAL_RED, %111'100'00
    NX_COP_WAIT 33
    NX_COP_COLOUR NX_PAL_RED, %111'011'00
    NX_COP_WAIT 36
    NX_COP_COLOUR NX_PAL_RED, %111'010'00
    NX_COP_WAIT 39
    NX_COP_COLOUR NX_PAL_RED, %111'001'00
    NX_COP_WAIT 40
    NX_COP_COLOUR NX_PAL_YELLOW, %111'101'00
    NX_COP_WAIT 42
    NX_COP_COLOUR NX_PAL_RED, %111'000'00
    NX_COP_WAIT 45
    NX_COP_COLOUR NX_PAL_RED, %110'000'00
    NX_COP_WAIT 48
    NX_COP_COLOUR NX_PAL_RED, %111'000'00
    NX_COP_WAIT 56
    NX_COP_COLOUR NX_PAL_YELLOW, %111'100'00
    ; Lines 64-175: gradients, the figure (NX_PAL_FIGURE) and the exhaust bands (set by NxSplashFire, uploaded with the bars
    ; from nxSplashAnim on).
    NX_COP_WAIT 64
    NX_COP_COLOUR NX_PAL_FIGURE, %111'111'11
    NX_COP_COLOUR NX_PAL_YELLOW, %111'111'00
    NX_COP_COLOUR NX_PAL_MAGENTA, %111'101'11
    NX_COP_WAIT 70
    NX_COP_COLOUR NX_PAL_FIGURE, %110'111'11
    NX_COP_WAIT 72
    NX_COP_COLOUR NX_PAL_MAGENTA, %111'011'11
    NX_COP_WAIT 80
    NX_COP_COLOUR NX_PAL_MAGENTA, %111'010'11
    NX_COP_WAIT 83
    NX_COP_COLOUR NX_PAL_FIGURE, %110'110'11
    NX_COP_WAIT 84
    NX_COP_COLOUR NX_PAL_FIGURE, %101'110'11
    NX_COP_WAIT 88
    NX_COP_COLOUR NX_PAL_MAGENTA, %111'001'11
    NX_COP_WAIT 96
    NX_COP_COLOUR NX_PAL_MAGENTA, %110'001'11
    NX_COP_WAIT 98
    NX_COP_COLOUR NX_PAL_FIGURE, %100'110'11
    NX_COP_WAIT 99
    NX_COP_COLOUR NX_PAL_FIGURE, %100'101'11
    NX_COP_WAIT 104
    NX_COP_COLOUR NX_PAL_MAGENTA, %101'001'11
    NX_COP_WAIT 112
nxSplashAnim:
nxFireBand0:
    NX_COP_COLOUR NX_PAL_RED, 0
    NX_COP_COLOUR NX_PAL_YELLOW, 0
    NX_COP_COLOUR NX_PAL_MAGENTA, %100'000'11
    NX_COP_WAIT 115
    NX_COP_COLOUR NX_PAL_FIGURE, %101'101'11
    NX_COP_WAIT 116
nxFireBand1:
    NX_COP_COLOUR NX_PAL_RED, 0
    NX_COP_COLOUR NX_PAL_YELLOW, 0
    NX_COP_WAIT 120
nxFireBand2:
    NX_COP_COLOUR NX_PAL_RED, 0
    NX_COP_COLOUR NX_PAL_YELLOW, 0
    NX_COP_COLOUR NX_PAL_MAGENTA, %011'000'11
    NX_COP_WAIT 124
nxFireBand3:
    NX_COP_COLOUR NX_PAL_RED, 0
    NX_COP_COLOUR NX_PAL_YELLOW, 0
    NX_COP_WAIT 128
nxFireBand4:
    NX_COP_COLOUR NX_PAL_RED, 0
    NX_COP_COLOUR NX_PAL_YELLOW, 0
    NX_COP_COLOUR NX_PAL_FIGURE, %110'110'11
    NX_COP_COLOUR NX_PAL_MAGENTA, %111'001'11
    NX_COP_WAIT 132
nxFireBand5:
    NX_COP_COLOUR NX_PAL_RED, 0
    NX_COP_COLOUR NX_PAL_YELLOW, 0
    NX_COP_WAIT 136
nxFireBand6:
    NX_COP_COLOUR NX_PAL_RED, 0
    NX_COP_COLOUR NX_PAL_YELLOW, 0
    NX_COP_COLOUR NX_PAL_CYAN, %110'111'11
    NX_COP_WAIT 138
    NX_COP_COLOUR NX_PAL_CYAN, %101'111'11
    NX_COP_WAIT 139
    NX_COP_COLOUR NX_PAL_FIGURE, %111'111'11
    NX_COP_WAIT 140
nxFireBand7:
    NX_COP_COLOUR NX_PAL_RED, 0
    NX_COP_COLOUR NX_PAL_YELLOW, 0
    NX_COP_COLOUR NX_PAL_CYAN, %100'111'11
    NX_COP_WAIT 142
    NX_COP_COLOUR NX_PAL_CYAN, %011'111'11
    NX_COP_WAIT 144
nxFireBand8:
    NX_COP_COLOUR NX_PAL_RED, 0
    NX_COP_COLOUR NX_PAL_YELLOW, 0
    NX_COP_COLOUR NX_PAL_FIGURE, %110'110'11
    NX_COP_COLOUR NX_PAL_CYAN, %010'111'11
    NX_COP_WAIT 146
    NX_COP_COLOUR NX_PAL_CYAN, %001'111'11
    NX_COP_WAIT 148
nxFireBand9:
    NX_COP_COLOUR NX_PAL_RED, 0
    NX_COP_COLOUR NX_PAL_YELLOW, 0
    NX_COP_COLOUR NX_PAL_CYAN, %000'111'11
    NX_COP_WAIT 149
    NX_COP_COLOUR NX_PAL_FIGURE, %101'101'11
    NX_COP_WAIT 150
    NX_COP_COLOUR NX_PAL_CYAN, %000'110'11
    NX_COP_WAIT 152
nxFireBand10:
    NX_COP_COLOUR NX_PAL_RED, 0
    NX_COP_COLOUR NX_PAL_YELLOW, 0
    NX_COP_COLOUR NX_PAL_CYAN, %000'111'11
    NX_COP_COLOUR NX_PAL_GREEN, %011'111'01
    NX_COP_WAIT 153
    NX_COP_COLOUR NX_PAL_FIGURE, %100'100'11
    NX_COP_WAIT 154
    NX_COP_COLOUR NX_PAL_GREEN, %010'111'01
    NX_COP_WAIT 156
nxFireBand11:
    NX_COP_COLOUR NX_PAL_RED, 0
    NX_COP_COLOUR NX_PAL_YELLOW, 0
    NX_COP_COLOUR NX_PAL_GREEN, %001'111'01
    NX_COP_WAIT 158
    NX_COP_COLOUR NX_PAL_GREEN, %000'111'01
    NX_COP_WAIT 160
nxFireBand12:
    NX_COP_COLOUR NX_PAL_RED, 0
    NX_COP_COLOUR NX_PAL_YELLOW, 0
    NX_COP_COLOUR NX_PAL_FIGURE, %011'011'11
    NX_COP_COLOUR NX_PAL_GREEN, %000'111'00
    NX_COP_WAIT 162
    NX_COP_COLOUR NX_PAL_GREEN, %000'110'00
    NX_COP_WAIT 164
nxFireBand13:
    NX_COP_COLOUR NX_PAL_RED, 0
    NX_COP_COLOUR NX_PAL_YELLOW, 0
    NX_COP_COLOUR NX_PAL_GREEN, %000'101'00
    NX_COP_WAIT 166
    NX_COP_COLOUR NX_PAL_GREEN, %000'100'00
    NX_COP_WAIT 168
nxFireBand14:
    NX_COP_COLOUR NX_PAL_RED, 0
    NX_COP_COLOUR NX_PAL_YELLOW, 0
    NX_COP_COLOUR NX_PAL_GREEN, %000'111'00
    NX_COP_WAIT 169
    NX_COP_COLOUR NX_PAL_FIGURE, %010'010'10
    NX_COP_WAIT 172
nxFireBand15:
    NX_COP_COLOUR NX_PAL_RED, 0
    NX_COP_COLOUR NX_PAL_YELLOW, 0
    ; Raster bars: colours set by NxSplashBars, then black and grey again.
nxSplashBars:
    DUP NX_BAR_LINES, barLine
    NX_COP_WAIT NX_BAR_TOP + barLine
    NX_COP_COLOUR NX_PAL_GREY, 0
    NX_COP_COLOUR NX_PAL_BORDER, 0
    EDUP
    NX_COP_WAIT NX_BAR_TOP + NX_BAR_LINES
    NX_COP_COLOUR NX_PAL_GREY, %101'101'10
    NX_COP_COLOUR NX_PAL_BORDER, %000'000'00
    DB $FF, $FF                                 ; HALT.
NX_SPLASH_COPPER_SIZE = $ - nxSplashCopper
    ASSERT NX_SPLASH_COPPER_SIZE <= 2048
