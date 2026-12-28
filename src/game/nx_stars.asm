;----------------------------------------------------------;
;              Starfield on Layer 2 (bank 0)               ;
;----------------------------------------------------------;
; Three layers of stars behind the ULA screen (black ULA pixels are transparent). The layers
; move against Jetman (or the flying rocket) at 1/8, 1/4 and 3/8 of his speed, which gives
; depth, and the stars twinkle: palette slots light up at random and fade out.
; The far layer is drawn once and moves by scrolling Layer 2 in hardware. The middle and near
; stars are drawn relative to that scroll, so they move only at 1/8 and 1/4 of Jetman's speed
; in the bitmap: when their layer has moved a whole pixel, each one puts back the pixels it
; covered and is drawn at its new place. Layer 2 is mapped at $0000-$1FFF with MMU slot 0
; (8K, 32 lines), then the ROM again. Called from NxInterrupt at 28 MHz with interrupts off.

NR_LAYER2_BANK_H12      = $12
NR_GLOBAL_TRANSP_H14    = $14
NR_LAYER2_SCROLL_X_H16  = $16
NR_LAYER2_SCROLL_Y_H17  = $17
NR_CLIP_LAYER2_H18      = $18
NR_FALLBACK_COLOUR_H4A  = $4A
NR_MMU0_H50             = $50
NR_LAYER2_CONTROL_H70   = $70
NR_LAYER2_SCROLL_XH_H71 = $71
PORT_LAYER2_H123B       = $123B

NX_L2_BANK              = 8                     ; 16K banks 8-10, not used by the game.
NX_L2_PAGE              = NX_L2_BANK * 2        ; Its first 8K page.
NX_MMU0_ROM             = $FF
NX_L2_VISIBLE           = %10                   ; Port $123B: Layer 2 visible.
NX_STAR_TOP             = 24                    ; No stars behind the score lines (clip).
NX_STAR_SLOTS           = 16                    ; Palette slots per layer.
NX_STAR_ALL_SLOTS       = 3 * NX_STAR_SLOTS
NX_STAR_LEVEL           = 16                    ; Sparkle: brightness 15, fading to 0.
NX_STAR_SPARKS          = 8                     ; Slots lit at the same time, at most.
NX_STAR_MAX_MOVE        = 8                     ; Bigger jumps (respawn): no star move.
NX_STAR_RECORD          = 8                     ; Middle and near stars (nx_stars_data.asm).
NX_KEY_ROW_S            = $FD                   ; Keyboard row A, S, D, F, G.
NX_KEY_BIT_S            = %00010
NX_CHEAT_S_INDEX        = 5                     ; nxCheatIndex when S is the next letter.

; Layer: stars, count, speed (1/256 pixel per pixel of Jetman), X and Y offsets (8.8, Y 0-191),
; the offsets (relative to the far layer) it is drawn at.
NX_SL_STARS             = 0
NX_SL_COUNT             = 2
NX_SL_SPEED             = 3
NX_SL_OFFX              = 4
NX_SL_OFFY              = 6
NX_SL_DRAWNX            = 8
NX_SL_DRAWNY            = 9
NX_SL_SIZE              = 10

;----------------------------------------------------------;
;                       NxStarsInit                        ;
;----------------------------------------------------------;
; Layer 2 cleared and on behind the ULA screen, colours, far stars. Called once at start,
; interrupts off.
NxStarsInit:
    NEXTREG NR_LAYER2_BANK_H12, NX_L2_BANK
    NEXTREG NR_LAYER2_CONTROL_H70, 0            ; 256x192, 8-bit.
    NEXTREG NR_LAYER2_SCROLL_X_H16, 0
    NEXTREG NR_LAYER2_SCROLL_XH_H71, 0
    NEXTREG NR_LAYER2_SCROLL_Y_H17, 0
    NEXTREG NR_CLIP_CONTROL_H1C, %00000001      ; Clip window: not over the score lines.
    NEXTREG NR_CLIP_LAYER2_H18, 0
    NEXTREG NR_CLIP_LAYER2_H18, 255
    NEXTREG NR_CLIP_LAYER2_H18, NX_STAR_TOP
    NEXTREG NR_CLIP_LAYER2_H18, 191
    NEXTREG NR_GLOBAL_TRANSP_H14, 0             ; Black ULA pixels show Layer 2.
    NEXTREG NR_FALLBACK_COLOUR_H4A, 0           ; Black where all layers are transparent.

    LD A, NX_L2_PAGE                            ; Clear the 6 pages.
.page
    NEXTREG NR_MMU0_H50, A
    LD HL, 0
    LD DE, 1
    LD BC, $1FFF
    LD (HL), L
    LDIR
    INC A
    CP NX_L2_PAGE + 6
    JR NZ, .page

    LD HL, nxStarLayer0                         ; Far stars: fixed in the bitmap.
    LD B, NX_STARS_FAR
.far
    LD E, (HL)
    INC HL
    LD D, (HL)
    INC HL
    LD A, D
    CALL NxStarPage
    LD A, (HL)
    INC HL
    LD (DE), A
    DJNZ .far
    NEXTREG NR_MMU0_H50, NX_MMU0_ROM
    LD BC, PORT_LAYER2_H123B
    LD A, NX_L2_VISIBLE
    OUT (C), A

    NEXTREG NR_PALETTE_CONTROL_H43, %0'001'0'0'0'0 ; Edit the Layer 2 palette.
    NEXTREG NR_PALETTE_INDEX_H40, 0
    NEXTREG NR_PALETTE_9BIT_H44, 0              ; 0: black (transparent).
    NEXTREG NR_PALETTE_9BIT_H44, 0
    LD C, 0                                     ; All slots: level 0.
.slot
    LD E, 0
    CALL NxStarColour
    INC C
    LD A, C
    CP NX_STAR_ALL_SLOTS
    JR NZ, .slot
    RET

; D = Y (0-191): maps its page at $0000, D = address high byte, A = page. Keeps E, HL, BC.
NxStarPage:
    LD A, D
    RLCA
    RLCA
    RLCA
    AND 7
    ADD A, NX_L2_PAGE
    NEXTREG NR_MMU0_H50, A
    PUSH AF
    LD A, D
    AND $1F
    LD D, A
    POP AF
    RET

;----------------------------------------------------------;
;                         NxStars                          ;
;----------------------------------------------------------;
; Every frame: S turns the stars off and on. Move the layers with Jetman or the rocket,
; scroll, redraw moved layers, twinkle.
NxStars:
    LD A, (nxCheatIndex)                        ; Cheat letters typed, now and a frame ago.
    LD HL, nxStarCheatPrev
    LD B, (HL)
    LD (HL), A
    LD C, A
    LD A, NX_KEY_ROW_S
    IN A, ($FE)
    CPL
    AND NX_KEY_BIT_S
    LD HL, nxStarKey
    CP (HL)
    LD (HL), A
    JR Z, .keyDone                              ; No change.
    OR A
    JR Z, .keyDone                              ; Released.
    LD A, NX_CHEAT_S_INDEX                      ; S of the code MIKLAS on the menu: no.
    CP B
    JR Z, .keyDone
    CP C
    JR Z, .keyDone
    LD A, (nxStarsOn)
    XOR 1
    LD (nxStarsOn), A
    ADD A, A                                    ; NX_L2_VISIBLE or 0.
    LD BC, PORT_LAYER2_H123B
    OUT (C), A
    XOR A
    LD (nxStarSrc), A                           ; No jump when they come back.
.keyDone
    LD A, (nxStarsOn)
    OR A
    RET Z

    CALL NxStarsSource
    LD IY, nxStarLayers
    CALL NxStarsMoveLayer
    LD IY, nxStarLayers + NX_SL_SIZE
    CALL NxStarsMoveLayer
    LD IY, nxStarLayers + 2 * NX_SL_SIZE
    CALL NxStarsMoveLayer

    ; Far layer: hardware scroll. A pixel at bitmap X, Y shows at X - scroll X, Y - scroll Y.
    LD A, (nxStarLayers + NX_SL_OFFX + 1)
    NEG
    NEXTREG NR_LAYER2_SCROLL_X_H16, A
    LD A, (nxStarLayers + NX_SL_OFFY + 1)
    OR A
    JR Z, .scrollY
    NEG
    ADD A, 192
.scrollY
    NEXTREG NR_LAYER2_SCROLL_Y_H17, A

    LD IY, nxStarLayers + NX_SL_SIZE            ; Middle layer.
    CALL NxStarsRelative
    JR Z, .near
    LD (nxStarsX+1), A
    LD A, E
    LD (nxStarsY+1), A
    CALL NxStarsDraw
.near
    LD IY, nxStarLayers + 2 * NX_SL_SIZE
    CALL NxStarsRelative
    JR Z, .drawn
    LD (nxStarsX+1), A
    LD A, E
    LD (nxStarsY+1), A
    CALL NxStarsDraw
.drawn
    NEXTREG NR_MMU0_H50, NX_MMU0_ROM
    LD A, (nxFrame)                             ; Twinkle every second frame.
    AND 1
    RET NZ
    JP NxStarsTwinkle

; IY = middle or near layer: NZ if its place relative to the far layer changed, then A = X,
; E = Y, HL = stars, B = count.
NxStarsRelative:
    LD A, (nxStarLayers + NX_SL_OFFY + 1)
    LD E, A
    LD A, (IY+NX_SL_OFFY+1)
    SUB E
    JR NC, .y
    ADD A, 192
.y
    LD E, A
    LD A, (nxStarLayers + NX_SL_OFFX + 1)
    LD D, A
    LD A, (IY+NX_SL_OFFX+1)
    SUB D
    CP (IY+NX_SL_DRAWNX)
    JR NZ, .changed
    LD D, A
    LD A, E
    CP (IY+NX_SL_DRAWNY)
    LD A, D
    RET Z
.changed
    LD (IY+NX_SL_DRAWNX), A
    LD (IY+NX_SL_DRAWNY), E
    LD L, (IY+NX_SL_STARS)
    LD H, (IY+NX_SL_STARS+1)
    LD B, (IY+NX_SL_COUNT)
    OR $FF                                      ; NZ.
    LD A, (IY+NX_SL_DRAWNX)
    RET

; HL = stars, B = count, X and Y offsets patched in at addX, addY: each star puts back the pixels it covered
; and is drawn at its new place.
    MACRO NX_STARS_LOOP addX, addY
.star
    LD A, (HL)                                  ; X.
    INC HL
addX
    ADD A, 0
    LD E, A
    LD A, (HL)                                  ; Y, modulo 192.
    INC HL
addY
    ADD A, 0
    JR C, .wrap
    CP 192
    JR C, .yOk
.wrap
    SUB 192
.yOk
    LD D, A
    LD C, (HL)                                  ; Colour.
    INC HL
    LD A, (HL)                                  ; Old page, 0: not drawn.
    OR A
    JR Z, .draw
    NEXTREG NR_MMU0_H50, A
    PUSH DE
    INC HL
    LD E, (HL)
    INC HL
    LD D, (HL)
    INC HL
    LD A, (HL)                                  ; Put back what was under it.
    LD (DE), A
    DEC HL
    DEC HL
    DEC HL
    POP DE
.draw
    LD A, D                                     ; Page of line D, D = address high byte.
    RLCA
    RLCA
    RLCA
    AND 7
    ADD A, NX_L2_PAGE
    LD (HL), A
    INC HL
    NEXTREG NR_MMU0_H50, A
    LD A, D
    AND $1F
    LD D, A
    LD (HL), E
    INC HL
    LD (HL), D
    INC HL
    LD A, (DE)                                  ; Save what is under it, draw.
    LD (HL), A
    INC HL
    LD A, C
    LD (DE), A
    INC HL
    DJNZ .star
    RET
    ENDM

NxStarsDraw:
    NX_STARS_LOOP nxStarsX, nxStarsY

; nxStarDX, nxStarDY = movement of Jetman (or the flying rocket) since the last frame.
NxStarsSource:
    XOR A
    LD (nxStarDX), A
    LD (nxStarDY), A
    LD C, 1
    LD A, (nxEntries + NX_E_FLAGS)
    BIT 0, A
    JR Z, .rocket
    LD A, (nxJetX)
    LD D, A
    LD A, (nxEntries + NX_E_BOTTOM)
    LD E, A
    JR .source
.rocket
    INC C
    LD A, (nxEntries + NX_SPR_ENTRY_SIZE + NX_E_FLAGS)
    BIT 0, A
    JR Z, .none
    LD A, (nxEntries + NX_SPR_ENTRY_SIZE + NX_E_LEFT)
    LD D, A
    LD A, (nxEntries + NX_SPR_ENTRY_SIZE + NX_E_BOTTOM)
    LD E, A
    JR .source
.none
    LD C, 0
.source
    LD HL, nxStarSrc
    LD A, (HL)
    LD (HL), C
    CP C
    JR NZ, .store                               ; Other source: no move.
    LD A, (nxStarLastX)
    LD B, A
    LD A, D
    SUB B
    CALL .limit
    LD (nxStarDX), A
    LD A, (nxStarLastY)
    LD B, A
    LD A, E
    SUB B
    CALL .limit
    LD (nxStarDY), A
.store
    LD A, D
    LD (nxStarLastX), A
    LD A, E
    LD (nxStarLastY), A
    RET
.limit                                          ; A signed, 0 if more than NX_STAR_MAX_MOVE.
    BIT 7, A
    JR Z, .positive
    CP -NX_STAR_MAX_MOVE
    RET NC
    XOR A
    RET
.positive
    CP NX_STAR_MAX_MOVE + 1
    RET C
    XOR A
    RET

; IY = layer: offsets -= movement * speed.
NxStarsMoveLayer:
    LD A, (nxStarDX)
    CALL .scaled
    LD L, (IY+NX_SL_OFFX)
    LD H, (IY+NX_SL_OFFX+1)
    OR A
    SBC HL, DE
    LD (IY+NX_SL_OFFX), L
    LD (IY+NX_SL_OFFX+1), H
    LD A, (nxStarDY)
    CALL .scaled
    LD L, (IY+NX_SL_OFFY)
    LD H, (IY+NX_SL_OFFY+1)
    OR A
    SBC HL, DE
    LD A, H                                     ; Keep Y in 0-191.
    CP 192
    JR C, .y
    CP 224
    JR NC, .below
    SUB 192
    JR .y2
.below
    ADD A, 192
.y2
    LD H, A
.y
    LD (IY+NX_SL_OFFY), L
    LD (IY+NX_SL_OFFY+1), H
    RET
.scaled                                         ; DE = A (signed) * speed.
    LD C, A
    BIT 7, A
    JR Z, .positive
    NEG
.positive
    LD D, A
    LD E, (IY+NX_SL_SPEED)
    MUL D, E
    BIT 7, C
    RET Z
    XOR A
    SUB E
    LD E, A
    SBC A, A
    SUB D
    LD D, A
    RET

; Twinkle: sometimes a palette slot lights up (one of NX_STAR_SPARKS at a time), then fades.
NxStarsTwinkle:
    NEXTREG NR_PALETTE_CONTROL_H43, %0'001'0'0'0'0 ; Edit the Layer 2 palette.
    CALL NxStarRandom
    LD A, L
    AND $7F
    CP NX_STAR_ALL_SLOTS
    JR NC, .fade
    LD C, A
    LD HL, nxStarSparks                         ; A free sparkle?
    LD B, NX_STAR_SPARKS
.find
    INC HL
    LD A, (HL)
    OR A
    JR Z, .free
    INC HL
    DJNZ .find
    JR .fade
.free
    LD (HL), NX_STAR_LEVEL
    DEC HL
    LD (HL), C
.fade
    LD HL, nxStarSparks
    LD B, NX_STAR_SPARKS
.sparkle
    LD C, (HL)                                  ; Slot.
    INC HL
    LD A, (HL)                                  ; Level.
    OR A
    JR Z, .next
    DEC A
    LD (HL), A
    LD E, A
    PUSH HL
    PUSH BC
    CALL NxStarColour
    POP BC
    POP HL
.next
    INC HL
    DJNZ .sparkle
    RET

; Palette slot C (0-47) gets the colour of level E (0-15). The Layer 2 palette is selected.
NxStarColour:
    LD A, C                                     ; Entry = layer * 32 + tint * 16 + level.
    AND $30
    ADD A, A
    ADD A, E
    LD E, A
    BIT 0, C
    JR Z, .tint
    ADD A, 16
    LD E, A
.tint
    LD A, C
    INC A                                       ; Palette index = slot + 1.
    NEXTREG NR_PALETTE_INDEX_H40, A
    LD HL, nxStarColours
    LD D, 0
    ADD HL, DE
    ADD HL, DE
    LD A, (HL)
    NEXTREG NR_PALETTE_9BIT_H44, A
    INC HL
    LD A, (HL)
    NEXTREG NR_PALETTE_9BIT_H44, A
    RET

; HL = next 16-bit xorshift random number.
NxStarRandom:
    LD HL, (nxStarSeed)
    LD A, H
    RRA
    LD A, L
    RRA
    XOR H
    LD H, A
    LD A, L
    RRA
    LD A, H
    RRA
    XOR L
    LD L, A
    XOR H
    LD H, A
    LD (nxStarSeed), HL
    RET

;----------------------------------------------------------;
;                          Data                            ;
;----------------------------------------------------------;
nxStarLayers:
    DW nxStarLayer0
    DB NX_STARS_FAR, 32
    DW $0000, $0000
    DB 0, 0
    DW nxStarLayer1
    DB NX_STARS_MID, 64
    DW $0000, $0000
    DB $FF, $FF                                 ; Not drawn yet.
    DW nxStarLayer2
    DB NX_STARS_NEAR, 96
    DW $0000, $0000
    DB $FF, $FF
nxStarsOn:      DB 1                            ; S turns them off and on.
nxStarKey:      DB 0                            ; S pressed in the last frame.
nxStarCheatPrev: DB 0                           ; nxCheatIndex a frame ago.
nxStarSrc:      DB 0                            ; 0 none, 1 Jetman, 2 rocket.
nxStarLastX:    DB 0
nxStarLastY:    DB 0
nxStarDX:       DB 0
nxStarDY:       DB 0
nxStarSeed:     DW $A5C3
    INCLUDE "nx_stars_data.asm"
nxStarSparks:   DS NX_STAR_SPARKS * 2, 0        ; Slot, level (0: free).
