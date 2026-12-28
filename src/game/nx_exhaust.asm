;----------------------------------------------------------;
;              Jetman's jetpack exhaust (Next)             ;
;----------------------------------------------------------;
; The game's flying bitmaps include a few pixels of exhaust under the jetpack. They differ
; between the 4 pre-shifted frames, which the game picks by X (X & 6), so the exhaust only
; changes when Jetman moves sideways and stands still when he flies up or down. On the Next:
;  - Jetman is drawn from copies of the 8 flying bitmaps without the exhaust (made at start by
;    NxExhaustInit with masks: the bottom 6 rows on the jetpack side), NxJetFlyGfx swaps them
;    in when the game draws Jetman.
;  - A hardware sprite (NX_EXHAUST_SPRITE, above the entries' sprites) shows an animated flame
;    under the nozzle whenever Jetman flies: 3 flame patterns (reserved, NX_EXHAUST_PATTERN)
;    in fire colours, which flicker as well (NxFireFlicker), switched every 2 frames and
;    mirrored every 4.
; The flame follows the sprites exactly: NxExhaust takes the position from Jetman's shadow
; table entry (the column and the flying frame his sprites were drawn from, in the same
; interrupt), not from his X: the game moves the bitmap in 2 pixel steps (pre-shifted frames).
; The nozzle is 3 pixels right of X facing right and 14 facing left (X even), 7 rows above
; his bottom row: nxJetNozzle has it from the left of each frame's column.
; Assembled in bank 0 with the other Next data (main.asm).

NX_EXHAUST_SPRITE       = 124                   ; Hardware sprites 124-127 are not in an entry.
NX_EXHAUST_PATTERN      = 124                   ; Patterns 124-126 (reserved in nxPatRef).
NX_EXHAUST_CENTRE       = 7                     ; Flame column in the patterns.
NX_EXHAUST_DY           = 32 - 6                ; Sprite Y - Jetman's bottom: below the nozzle.
NX_JET_FLY_FRAMES       = 8                     ; jetman_sprite_table: fly right 1-4, left 4-1.
NX_JET_FLY_SIZE         = 3 + 3 * 24            ; Largest flying bitmap.
NX_JET_EXHAUST_ROWS     = 6
NR_SPRITE_ATTR4_H39     = $39

; Called once at start: copies of the flying bitmaps without the exhaust, flame patterns.
NxExhaustInit:
    LD HL, jetman_sprite_table
    LD DE, nxJetFlyGfx
    LD IX, nxJetFlyMasks
    LD B, NX_JET_FLY_FRAMES
.bitmap
    PUSH BC
    PUSH HL
    LD A, (HL)                                  ; HL = bitmap.
    INC HL
    LD H, (HL)
    LD L, A
    PUSH DE
    LD BC, NX_JET_FLY_SIZE                      ; Copy (narrow ones with a few extra bytes).
    LDIR
    POP HL                                      ; HL = copy.
    PUSH DE
    INC HL
    LD A, (HL)                                  ; Width.
    INC HL
    INC HL
    LD E, A
    LD D, NX_JET_EXHAUST_ROWS
    MUL D, E
    LD B, E                                     ; Bytes of the bottom rows.
    PUSH IX
.mask
    LD A, (IX+0)
    AND (HL)
    LD (HL), A
    INC HL
    INC IX
    DJNZ .mask
    POP IX
    LD DE, 3 * NX_JET_EXHAUST_ROWS
    ADD IX, DE
    POP DE                                      ; Next copy.
    POP HL
    INC HL
    INC HL
    POP BC
    DJNZ .bitmap

    LD HL, nxExhaust1                           ; Flame patterns.
    LD A, NX_EXHAUST_PATTERN >> 1               ; Pattern 124: 4-bit, first half of slot 62.
    LD BC, PORT_SPRITE_SLOT_H303B
    OUT (C), A
    LD BC, 0 << 8 | PORT_SPRITE_PATTERN_H5B     ; 3 * 128 bytes.
    OTIR
    LD B, 128
    OTIR
    RET

; NxActorUpdate, Jetman: DE = bitmap. A flying bitmap becomes its copy without the exhaust.
; Keeps BC, HL.
NxJetFlyGfx:
    PUSH BC
    PUSH HL
    LD HL, jetman_sprite_table
    LD B, 0
.find
    LD A, (HL)
    INC HL
    CP E
    JR NZ, .next
    LD A, (HL)
    CP D
    JR Z, .found
.next
    INC HL
    INC B
    LD A, B
    CP NX_JET_FLY_FRAMES
    JR C, .find
    POP HL                                      ; Walking: the game's bitmap.
    POP BC
    RET
.found
    LD E, B
    LD D, NX_JET_FLY_SIZE
    MUL D, E
    LD HL, nxJetFlyGfx
    ADD HL, DE
    EX DE, HL
    POP HL
    POP BC
    RET

; Called by NxRenderSprites every frame (interrupt): the flame under the nozzle while Jetman
; flies, else hidden.
NxExhaust:
    NEXTREG NR_SPRITE_NUMBER_H34, NX_EXHAUST_SPRITE
    LD A, (nxEntries + NX_E_FLAGS)              ; Jetman (entry 0) shown and flying?
    AND NX_F_VISIBLE
    JR Z, .hide
    LD HL, (nxEntries + NX_E_GFX)               ; Flying frame = (bitmap - nxJetFlyGfx) / size.
    LD DE, nxJetFlyGfx
    OR A
    SBC HL, DE
    JR C, .hide                                 ; Walking.
    LD DE, NX_JET_FLY_SIZE
    LD B, 0
.frame
    OR A
    SBC HL, DE
    JR C, .frameFound
    INC B
    JR .frame
.frameFound
    LD A, B
    CP NX_JET_FLY_FRAMES
    JR NC, .hide
    LD HL, nxJetNozzle
    ADD HL, A
    LD A, (HL)                                  ; Nozzle - column + 32 - flame centre.
    LD HL, (nxEntries + NX_E_LEFT - 1)
    LD L, A
    LD A, H                                     ; Column.
    LD H, 0
    ADD HL, A                                   ; X, 9 bit.
    LD A, L
    NEXTREG NR_SPRITE_ATTR0_H35, A
    LD A, (nxEntries + NX_E_BOTTOM)
    ADD A, NX_EXHAUST_DY
    NEXTREG NR_SPRITE_ATTR1_H36, A
    LD A, (nxFrame)                             ; Mirrored every 4 frames.
    AND %100
    ADD A, A                                    ; Bit 3: X mirror.
    OR NX_SPR_FAMILY_FIRE << 4
    OR H                                        ; X bit 8.
    NEXTREG NR_SPRITE_ATTR2_H37, A
    LD A, (nxFrame)                             ; Pattern: changes every 2 frames.
    RRCA
    AND 3
    LD HL, nxExhaustSeq
    ADD HL, A
    LD A, (HL)
    SRL A                                       ; Pattern / 2, carry = N6.
    PUSH AF
    OR %11000000                                ; Visible, attribute 4 used.
    NEXTREG NR_SPRITE_ATTR3_H38, A
    POP AF
    LD A, %10000000                             ; 4-bit pattern.
    JR NC, .n6
    LD A, %11000000                             ; 4-bit pattern, second half (N6).
.n6
    NEXTREG NR_SPRITE_ATTR4_H39, A
    RET
.hide
    NEXTREG NR_SPRITE_ATTR3_H38, 0
    RET

; Per flying frame (jetman_sprite_table order): nozzle centre - column, + 32 (sprite X) - the
; flame column in the patterns. Right 1-4 (X & 6 = 0, 2, 4, 6), left 4-1.
nxJetNozzle:
    DB 3 + 32 - NX_EXHAUST_CENTRE, 5 + 32 - NX_EXHAUST_CENTRE
    DB 7 + 32 - NX_EXHAUST_CENTRE, 9 + 32 - NX_EXHAUST_CENTRE
    DB 14 + 32 - NX_EXHAUST_CENTRE, 16 + 32 - NX_EXHAUST_CENTRE
    DB 10 + 32 - NX_EXHAUST_CENTRE, 12 + 32 - NX_EXHAUST_CENTRE
nxExhaustSeq:   DB NX_EXHAUST_PATTERN, NX_EXHAUST_PATTERN + 1, NX_EXHAUST_PATTERN + 2
                DB NX_EXHAUST_PATTERN + 1

; AND masks of the bottom 6 rows (width bytes each, 18 per frame): 0 = exhaust, cleared.
; Right: pixels left of X + 8, left: pixels from X + 9 on (the legs are on the other side).
nxJetFlyMasks:
    DB $00, $FF, $00, $FF, $00, $FF, $00, $FF, $00, $FF, $00, $FF, $FF, $FF, $FF, $FF, $FF, $FF ; right1
    DB $00, $3F, $FF, $00, $3F, $FF, $00, $3F, $FF, $00, $3F, $FF, $00, $3F, $FF, $00, $3F, $FF ; right2
    DB $00, $0F, $FF, $00, $0F, $FF, $00, $0F, $FF, $00, $0F, $FF, $00, $0F, $FF, $00, $0F, $FF ; right3
    DB $00, $03, $FF, $00, $03, $FF, $00, $03, $FF, $00, $03, $FF, $00, $03, $FF, $00, $03, $FF ; right4
    DB $FF, $80, $00, $FF, $80, $00, $FF, $80, $00, $FF, $80, $00, $FF, $80, $00, $FF, $80, $00 ; left4
    DB $FF, $E0, $00, $FF, $E0, $00, $FF, $E0, $00, $FF, $E0, $00, $FF, $E0, $00, $FF, $E0, $00 ; left3
    DB $F8, $00, $F8, $00, $F8, $00, $F8, $00, $F8, $00, $F8, $00, $FF, $FF, $FF, $FF, $FF, $FF ; left2
    DB $FE, $00, $FE, $00, $FE, $00, $FE, $00, $FE, $00, $FE, $00, $FF, $FF, $FF, $FF, $FF, $FF ; left1

nxExhaust1:                                    ; 16x16, 4 bit, fire colours 1 (white-hot) - 8.
    DB $00, $00, $02, $11, $12, $00, $00, $00
    DB $00, $00, $03, $21, $23, $00, $00, $00
    DB $00, $00, $04, $32, $34, $00, $00, $00
    DB $00, $00, $00, $54, $30, $00, $00, $00
    DB $00, $00, $00, $65, $40, $00, $00, $00
    DB $00, $00, $00, $07, $00, $00, $00, $00
    DB $00, $00, $00, $08, $00, $00, $00, $00
    DB $00, $00, $00, $00, $00, $00, $00, $00
    DB $00, $00, $00, $00, $00, $00, $00, $00
    DB $00, $00, $00, $00, $00, $00, $00, $00
    DB $00, $00, $00, $00, $00, $00, $00, $00
    DB $00, $00, $00, $00, $00, $00, $00, $00
    DB $00, $00, $00, $00, $00, $00, $00, $00
    DB $00, $00, $00, $00, $00, $00, $00, $00
    DB $00, $00, $00, $00, $00, $00, $00, $00
    DB $00, $00, $00, $00, $00, $00, $00, $00
nxExhaust2:                                    ; 16x16, 4 bit, fire colours 1 (white-hot) - 8.
    DB $00, $00, $02, $11, $12, $00, $00, $00
    DB $00, $00, $03, $11, $23, $00, $00, $00
    DB $00, $00, $04, $21, $34, $00, $00, $00
    DB $00, $00, $00, $32, $40, $00, $00, $00
    DB $00, $00, $00, $43, $50, $00, $00, $00
    DB $00, $00, $00, $54, $00, $00, $00, $00
    DB $00, $00, $00, $05, $60, $00, $00, $00
    DB $00, $00, $00, $06, $00, $00, $00, $00
    DB $00, $00, $00, $08, $00, $00, $00, $00
    DB $00, $00, $00, $00, $00, $00, $00, $00
    DB $00, $00, $00, $00, $00, $00, $00, $00
    DB $00, $00, $00, $00, $00, $00, $00, $00
    DB $00, $00, $00, $00, $00, $00, $00, $00
    DB $00, $00, $00, $00, $00, $00, $00, $00
    DB $00, $00, $00, $00, $00, $00, $00, $00
    DB $00, $00, $00, $00, $00, $00, $00, $00
nxExhaust3:                                    ; 16x16, 4 bit, fire colours 1 (white-hot) - 8.
    DB $00, $00, $02, $11, $12, $00, $00, $00
    DB $00, $00, $03, $21, $23, $00, $00, $00
    DB $00, $00, $04, $32, $34, $00, $00, $00
    DB $00, $00, $00, $53, $50, $00, $00, $00
    DB $00, $00, $00, $05, $00, $00, $00, $00
    DB $00, $00, $00, $07, $00, $00, $00, $00
    DB $00, $00, $00, $00, $00, $00, $00, $00
    DB $00, $00, $00, $00, $00, $00, $00, $00
    DB $00, $00, $00, $00, $00, $00, $00, $00
    DB $00, $00, $00, $00, $00, $00, $00, $00
    DB $00, $00, $00, $00, $00, $00, $00, $00
    DB $00, $00, $00, $00, $00, $00, $00, $00
    DB $00, $00, $00, $00, $00, $00, $00, $00
    DB $00, $00, $00, $00, $00, $00, $00, $00
    DB $00, $00, $00, $00, $00, $00, $00, $00
    DB $00, $00, $00, $00, $00, $00, $00, $00

nxJetFlyGfx:    DS NX_JET_FLY_FRAMES * NX_JET_FLY_SIZE ; Flying bitmaps without the exhaust.
