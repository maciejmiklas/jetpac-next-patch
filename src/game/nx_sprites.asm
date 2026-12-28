;----------------------------------------------------------;
;                 Hardware sprites (Next)                  ;
;----------------------------------------------------------;
; The game draws its sprites (Jetman, aliens, items, rocket, explosions) in software: each
; actor update calls ActorUpdate with the actor's sprite bitmap, then MaskSprite erases the
; old and draws the new image on the ULA screen. On the Next:
;  - MaskSprite and ColourizeSprite do not write to the screen anymore (patched in jetpac.asm),
;    the game logic runs unchanged. Platforms, lasers, texts and lives stay on the ULA.
;  - Hooks record the current bitmap and position of each actor in a shadow table:
;      ActorUpdate (NxActorUpdate)        - actor shows bitmap G at its position,
;      ActorEraseDestroyed                - actor removed,
;      AnimateExplosion_2 (NxExplosionFade) - explosion fades out,
;    The thruster (Jetman's take-off) shows fire and smoke instead of an explosion, see
;    nx_thrust.asm.
;      ClearScreen                        - everything removed,
;      BufferCopySpriteData               - alien/item buffers rewritten (content checksums),
;      ColourizeSprite                    - rocket colours (fuel), per 8 pixel band.
;    An actor is also hidden when its object becomes inactive (first byte 0).
;  - Once per frame (in the interrupt) NxRenderSprites draws the entries that changed (hooks
;    mark them dirty) with hardware sprites, the hardware keeps the others. Each bitmap is split into 16x8 pixel cells, one 4-bit sprite each, at the same
;    position the software would draw it (bitmaps are pre-shifted, drawn at a character column).
;    Patterns are generated from the bitmaps: every pixel gets a shade by its row (light top,
;    dark bottom), pixels on a top edge get a highlight. The colour comes from the actor's
;    attribute (ink selects one of 16 palettes). All 128 patterns are a cache, keyed by bitmap,
;    band and column (the bitmaps are pre-shifted, a moving actor shows several bitmaps), so
;    a pattern is generated only the first time a bitmap is shown.
;  - Each entry has its own hardware sprites and holds references to the patterns it shows,
;    the cache only reuses patterns that no entry shows (oldest first).
;  - NxRenderSprites runs in the interrupt and takes CPU time from the 3.5 MHz game. The time
;    is paid back in the pauses of FrameRateLimiter (main.asm), but it should stay short.
;
; Bitmap format (gfx_xxx and buffers): byte 0 X offset, byte 1 width in bytes (1-3), byte 2
; height (rows), then the rows from the bottom up, "width" bytes each. The actor position
; (object +1 X, +2 Y) is the bottom left, the bitmap is drawn at column (X + offset) / 8.

NX_SPR_ENTRIES          = 15                    ; Shadow table entries.
NX_SPR_ENTRY_SIZE       = 8
NX_SPR_CELLS            = 6                     ; Max. 16x8 cells per entry: 2 columns x 3 bands.
NX_F_VISIBLE            = %001                  ; Entry flags.
NX_F_FADE               = %010
NX_F_DIRTY              = %100                  ; Changed: NxRenderSprites redraws it.
NX_F_EXPLOSION          = %1000                 ; Shows an explosion bitmap.
NX_F_STEP               = %110000               ; Fade step 0-2 (explosion frames 3-5).
NX_CARRY_ENTRY          = 5                     ; Rocket module / fuel pod, can be carried.
NX_SPARK_PATTERN        = 127                   ; Reserved pattern: spark of explosions.
                                                ; 124-126: jetpack flame (nx_exhaust.asm).
NX_SPARKS               = 4
NX_SPARK_FRAMES         = 24                    ; Lifetime of the sparks.
NX_SPR_FAMILY_EMBERS    = 10                    ; Dim red: first fade step, old sparks.
NX_SPR_FAMILY_SMOKE     = 15                    ; Dim white: smoke.
NX_PAT_SLOTS            = 128                   ; 4-bit hardware patterns, all used as a cache.
NX_PAT_PROBES           = 8                     ; Cache slots tried per lookup.
NX_PAT_SLOT_SIZE        = 8                     ; nxPatCache: bitmap (2), cell, last use, sum.
NX_BUFFERS              = 8                     ; Alien and item buffers (rewritten bitmaps).
NX_SPR_MAX              = 128                   ; Hardware sprites.
NX_SPR_ROCKET_ENTRY     = 1                     ; Rocket: entries 1-3 modules, 4 flames.
NX_SPR_FAMILY_FIRE      = 8                     ; Palette for the rocket flames.
NX_SPR_FAMILY_DIM       = 8                     ; Added to the ink for fading explosions.

NR_SPRITE_NUMBER_H34    = $34
NR_SPRITE_ATTR3_H38     = $38
NR_SPRITE_ATTR0_H35     = $35                   ; $35-$39: attributes 0-4 of the sprite NR $34.
NR_SPRITE_ATTR1_H36     = $36
NR_SPRITE_ATTR2_H37     = $37
NR_SPRITE_ATTR4_INC_H79 = $79                   ; Attribute 4, then increments the sprite number.
NR_CLIP_SPRITES_H19     = $19
NR_CLIP_CONTROL_H1C     = $1C
NR_PALETTE_INDEX_H40    = $40
NR_PALETTE_CONTROL_H43  = $43
NR_PALETTE_9BIT_H44     = $44
NR_SPRITE_TRANSP_H4B    = $4B
PORT_SPRITE_SLOT_H303B  = $303B
PORT_SPRITE_PATTERN_H5B = $5B

; Shadow table entry.
NX_E_FLAGS              = 0                     ; NX_F_xxx.
NX_E_GFX                = 1                     ; 2 bytes: bitmap header address.
NX_E_LEFT               = 3                     ; Left pixel column (multiple of 8).
NX_E_BOTTOM             = 4                     ; Bottom row.
NX_E_OBJECT             = 5                     ; Low byte of the object address ($5Dxx).
NX_E_INK                = 6                     ; Ink (0-7) of the object when it was recorded.
NX_E_KIND               = 7                     ; 0 normal, 1-3 rocket module, 4 flames,
                                                ; 5 thruster (NX_KIND_THRUST).

;----------------------------------------------------------;
;                      NxSpritesInit                       ;
;----------------------------------------------------------;
; Sprites on, palette, everything hidden. Called once at start.
NxSpritesInit:
    NEXTREG NR_SPR_LAYERS_H15, %0'0'0'010'0'1   ; Sprites visible (clipped to the paper), S U L.
    NEXTREG NR_SPRITE_TRANSP_H4B, 0             ; 4-bit sprites: index 0 transparent.
    NEXTREG NR_CLIP_CONTROL_H1C, %00000010      ; Reset the sprite clip window index.
    NEXTREG NR_CLIP_SPRITES_H19, 0
    NEXTREG NR_CLIP_SPRITES_H19, 255
    NEXTREG NR_CLIP_SPRITES_H19, 0
    NEXTREG NR_CLIP_SPRITES_H19, 191

    ; Palette: first sprite palette, 256 colours, 9 bit.
    NEXTREG NR_PALETTE_CONTROL_H43, %0'010'0'0'0'0
    NEXTREG NR_PALETTE_INDEX_H40, 0
    LD HL, nxSpritePalette
    LD B, 0                                     ; 256 colours.
.palette
    LD A, (HL)
    INC HL
    NEXTREG NR_PALETTE_9BIT_H44, A
    LD A, (HL)
    INC HL
    NEXTREG NR_PALETTE_9BIT_H44, A
    DJNZ .palette

    ; Spark pattern: a 3x3 star in the top left corner, white-hot centre.
    LD A, NX_SPARK_PATTERN >> 1 | %10000000
    LD BC, PORT_SPRITE_SLOT_H303B
    OUT (C), A
    LD HL, nxSparkGfx
    LD BC, 24 << 8 | PORT_SPRITE_PATTERN_H5B
    OTIR
    LD B, 128 - 24
    XOR A
.sparkRest
    OUT (C), A
    DJNZ .sparkRest

    CALL NxExhaustInit                          ; Jetpack exhaust (nx_exhaust.asm).
    CALL NxInvalidatePatterns
    JP NxHideAll

;----------------------------------------------------------;
;                         Hooks                            ;
;----------------------------------------------------------;

; ActorUpdate: DE = bitmap header, IX = actor object. Records bitmap, position and ink, the
; entry is marked dirty only if something changed.
NxActorUpdate:
    NX_FAST
    PUSH AF
    PUSH BC
    PUSH DE
    PUSH HL
    CALL NxEntryFromIX                          ; HL = entry, A = entry index.
    JP C, .done
    LD (nxHookIdx), A
    OR A
    JR NZ, .notJetman
    LD A, (IX+$01)                              ; Jetman X, for the carried item.
    LD (nxJetX), A
    CALL NxJetFlyGfx                            ; Flying: bitmap without the exhaust.
    XOR A
.notJetman
    CP NX_SPR_ROCKET_ENTRY
    JR NZ, .store
    CALL NxRocketSub                            ; Rocket: the entry depends on the bitmap.
.store
    CALL NxIsExplosion
    LD A, NX_F_VISIBLE | NX_F_DIRTY
    JR NZ, .flags
    LD A, (nxHookIdx)                           ; Take-off: fire and smoke (nx_thrust.asm).
    CP NX_THRUST_ENTRY
    JR Z, .thrust
    LD A, NX_F_VISIBLE | NX_F_DIRTY | NX_F_EXPLOSION
.flags
    LD (nxHookFlags), A
    LD A, (DE)                                  ; X offset of the bitmap.
    ADD A, (IX+$01)
    AND $F8                                     ; Character column, like Coord2Scr.
    LD B, A
.bottom
    LD C, (IX+$02)                              ; Bottom row.
    LD A, I                                     ; P/V = interrupts enabled.
    PUSH AF
    DI                                          ; NxInterrupt must not see half an entry.
    PUSH HL
    LD A, (HL)
    AND NX_F_VISIBLE | NX_F_FADE
    CP NX_F_VISIBLE
    JR NZ, .changed
    INC HL
    LD A, (HL)
    CP E
    JR NZ, .changed
    INC HL
    LD A, (HL)
    CP D
    JR NZ, .changed
    INC HL
    LD A, (HL)
    CP B
    JR NZ, .changed
    INC HL
    LD A, (HL)
    CP C
    JR NZ, .changed
    INC HL
    INC HL
    LD A, (IX+$03)
    AND 7
    CP (HL)
    JR Z, .same
.changed
    POP HL
    PUSH HL
    LD A, (nxHookFlags)
    BIT 3, A                                    ; NX_F_EXPLOSION:
    JR Z, .setFlags
    BIT 3, (HL)
    JR NZ, .setFlags
    PUSH HL                                     ; ... new explosion: remember its start.
    LD A, (nxHookIdx)
    ADD A, nxExplStart & $FF
    LD L, A
    LD A, nxExplStart >> 8
    ADC A, 0
    LD H, A
    LD A, (nxFrame)
    LD (HL), A
    POP HL
    LD A, (nxHookFlags)
.setFlags
    LD (HL), A
    INC HL
    LD (HL), E                                  ; Bitmap.
    INC HL
    LD (HL), D
    INC HL
    LD (HL), B                                  ; Left.
    INC HL
    LD (HL), C                                  ; Bottom.
    INC HL
    INC HL
    LD A, (IX+$03)
    AND 7
    LD (HL), A                                  ; Ink.
.same
    POP HL
    POP AF
    JP PO, .done
    EI
.done
    POP HL
    POP DE
    POP BC
    POP AF
    NX_SLOW
    LD L, (IX+$01)                              ; Replaced instruction.
    JP ActorUpdate+3
.thrust
    CALL NxThrustUpdate                         ; DE = fire bitmap, B = left pixel.
    JP C, .done                                 ; Already shown: NxThrustTick draws it.
    LD A, NX_F_VISIBLE | NX_F_DIRTY
    LD (nxHookFlags), A
    JR .bottom

; ActorEraseDestroyed: the actor (for the rocket: the flames) is removed.
NxEraseDestroyed:
    NX_FAST
    PUSH AF
    PUSH DE
    PUSH HL
    CALL NxEntryFromIX
    JR C, .done
    CP NX_SPR_ROCKET_ENTRY
    JR NZ, .hide
    LD DE, 3 * NX_SPR_ENTRY_SIZE                ; Rocket: only the flames are destroyed.
    ADD HL, DE
.hide
    BIT 0, (HL)
    JR Z, .done
    LD (HL), NX_F_DIRTY                         ; Hidden, NxRenderSprites removes it.
.done
    POP HL
    POP DE
    POP AF
    NX_SLOW
    EXX                                         ; Replaced instructions.
    XOR A
    LD C, A
    JP ActorEraseDestroyed+3

; AnimateExplosion_2: second half of an explosion, the original erases it step by step.
NxExplosionFade:
    NX_FAST
    PUSH AF
    PUSH HL
    PUSH BC
    CALL NxEntryFromIX
    JR C, .done
    CP NX_THRUST_ENTRY                          ; Take-off: own timeline (NxThrustTick).
    JR Z, .done
    LD A, (IX+$04)                              ; Explosion frame 3-5: fade step 0-2.
    SUB 3
    JR NC, .step
    XOR A
.step
    CP 3
    JR C, .stepOk
    LD A, 2
.stepOk
    RLCA
    RLCA
    RLCA
    RLCA
    OR NX_F_FADE
    LD B, A
    LD A, (HL)
    AND NX_F_FADE | NX_F_STEP
    CP B
    JR Z, .done
    LD A, (HL)
    AND ~(NX_F_FADE | NX_F_STEP) & $FF
    OR B
    OR NX_F_DIRTY
    LD (HL), A
.done
    POP BC
    POP HL
    POP AF
    NX_SLOW
    EXX                                         ; ActorEraseDestroyed without the hook.
    XOR A
    LD C, A
    JP ActorEraseDestroyed+3

; ClearScreen: all sprites are removed.
NxClearScreen:
    NX_FAST
    PUSH AF
    PUSH BC
    PUSH DE
    PUSH HL
    LD HL, nxEntries
    LD DE, NX_SPR_ENTRY_SIZE
    LD B, NX_SPR_ENTRIES
.entry
    LD (HL), NX_F_DIRTY                         ; Hidden, NxRenderSprites removes them.
    ADD HL, DE
    DJNZ .entry
    POP HL
    POP DE
    POP BC
    POP AF
    NX_SLOW
    LD HL, $4000                                ; Replaced instruction.
    JP ClearScreen+3

; BufferCopySpriteData: the alien/item buffers are rewritten (the copy can take more than a
; frame). NxRenderSprites checks their content in the next frames.
NxBufferCopy:
    PUSH AF
    LD A, 4
    LD (nxBufChanged), A
    POP AF
    PUSH HL                                     ; Replaced instructions.
    EX DE, HL
    EXX
    JP BufferCopySpriteData+3

; ColourizeSprite: records the rocket colour of each 8 pixel band (fuel display).
NxColourize:
    NX_FAST
    PUSH AF
    PUSH DE
    PUSH HL
    PUSH IX
    POP HL
    LD DE, rocket_state
    OR A
    SBC HL, DE
    JR NZ, .done
    LD A, (actor_coords+1)                      ; Y of the coloured band.
    LD E, A
    LD A, (IX+$02)                              ; Rocket bottom.
    SUB E
    JR C, .done
    RRCA
    RRCA
    RRCA
    AND $1F                                     ; Band, 0 = bottom.
    CP 8
    JR NC, .done
    LD E, A
    LD D, 0
    LD HL, nxRocketBand
    ADD HL, DE
    LD A, (IX+$03)
    CP (HL)
    JR Z, .done
    LD (HL), A
    LD HL, nxEntries + NX_SPR_ROCKET_ENTRY * NX_SPR_ENTRY_SIZE
    LD DE, NX_SPR_ENTRY_SIZE
    SET 2, (HL)                                 ; NX_F_DIRTY: the 3 modules.
    ADD HL, DE
    SET 2, (HL)
    ADD HL, DE
    SET 2, (HL)
.done
    POP HL
    POP DE
    POP AF
    NX_SLOW
    EXX                                         ; Replaced instructions.
    LD HL, (actor_coords)
    JP ColourizeSprite+4

;----------------------------------------------------------;
;                     NxRenderSprites                      ;
;----------------------------------------------------------;
; Draws the shadow table with hardware sprites, called by NxInterrupt at the start of each
; frame. Only entries that changed (NX_F_DIRTY) are drawn again, the hardware keeps the others.
; Each entry has its own hardware sprites (nxEntrySpr) and holds a reference to the patterns
; it shows (nxEntryPats, nxPatRef), so the cache does not reuse them.
NxRenderSprites:
    PUSH IX
    LD HL, nxFrame
    INC (HL)
    LD A, (nxBufChanged)
    OR A
    CALL NZ, NxBufferSums
    CALL NxFireFlicker
    CALL NxThrustTick                           ; Take-off fire and smoke (nx_thrust.asm).
    LD IX, nxEntries
    XOR A
    LD (nxEntryIdx), A
.entry
    LD A, (nxEntryIdx)
    CP NX_CARRY_ENTRY
    CALL Z, NxCarried
    LD A, (IX+NX_E_FLAGS)
    AND NX_F_VISIBLE | NX_F_EXPLOSION
    CP NX_F_VISIBLE | NX_F_EXPLOSION
    JR NZ, .notExploding
    SET 2, (IX+NX_E_FLAGS)                      ; Explosion: sparks move every frame.
.notExploding
    BIT 0, (IX+NX_E_FLAGS)
    JR Z, .checkDirty
    LD L, (IX+NX_E_OBJECT)                      ; Visible: object still active?
    LD H, $5D
    LD A, (HL)
    AND $3F
    JR NZ, .checkDirty
    LD (IX+NX_E_FLAGS), NX_F_DIRTY              ; No: remove it.
.checkDirty
    BIT 2, (IX+NX_E_FLAGS)
    CALL NZ, NxRedrawEntry
    LD DE, NX_SPR_ENTRY_SIZE
    ADD IX, DE
    LD HL, nxEntryIdx
    INC (HL)
    LD A, (HL)
    CP NX_SPR_ENTRIES
    JR C, .entry
    CALL NxExhaust                              ; Jetpack flame (nx_exhaust.asm).
    POP IX
    RET

; IX = entry nxEntryIdx. Releases its patterns, draws it (if visible) and hides the sprites
; of the last draw that are not used anymore.
NxRedrawEntry:
    RES 2, (IX+NX_E_FLAGS)
    LD A, (nxEntryIdx)                          ; nxPatList = patterns of this entry.
    LD L, A
    ADD A, A
    ADD A, L
    ADD A, A                                    ; * NX_SPR_CELLS.
    LD E, A
    LD D, 0
    LD HL, nxEntryPats
    ADD HL, DE
    LD (nxPatList), HL

    ; Same bitmap as at the last draw: the patterns stay, only the position or the colour
    ; changed. Else nxEntryLastG = the new bitmap (0 if hidden) and the patterns are released.
    LD A, (nxEntryIdx)
    ADD A, A
    LD E, A
    LD D, 0
    LD HL, nxEntryLastG
    ADD HL, DE
    XOR A
    LD (nxMoveOnly), A
    LD DE, 0
    BIT 0, (IX+NX_E_FLAGS)
    JR Z, .newBitmap
    LD E, (IX+NX_E_GFX)
    LD D, (IX+NX_E_GFX+1)
    LD A, (HL)
    CP E
    JR NZ, .newBitmap
    INC HL
    LD A, (HL)
    DEC HL
    CP D
    JR NZ, .newBitmap
    LD A, 1
    LD (nxMoveOnly), A
    JR .sprites
.newBitmap
    LD (HL), E
    INC HL
    LD (HL), D
    LD HL, (nxPatList)
    LD B, NX_SPR_CELLS
.release
    LD A, (HL)
    CP $FF
    JR Z, .released
    LD (HL), $FF
    PUSH HL
    LD E, A
    LD D, 0
    LD HL, nxPatRef
    ADD HL, DE
    DEC (HL)
    POP HL
.released
    INC HL
    DJNZ .release

.sprites
    LD A, (nxEntryIdx)                          ; Sprites of this entry.
    LD E, A
    LD D, 0
    LD HL, nxEntrySpr
    ADD HL, DE
    LD A, (HL)
    LD (nxSprCount), A
    INC HL
    LD A, (HL)
    LD (nxSprLimit), A
    LD A, (nxSprCount)
    NEXTREG NR_SPRITE_NUMBER_H34, A
    BIT 0, (IX+NX_E_FLAGS)
    CALL NZ, NxDrawEntry
    LD A, (IX+NX_E_FLAGS)
    AND NX_F_VISIBLE | NX_F_EXPLOSION
    CP NX_F_VISIBLE | NX_F_EXPLOSION
    CALL Z, NxSparks

    LD A, (nxEntryIdx)
    LD E, A
    LD D, 0
    LD HL, nxEntryEnd
    ADD HL, DE
    LD B, (HL)                                  ; End of the last draw.
    LD A, (nxSprCount)
    LD (HL), A
.hide
    CP B
    RET NC
    NEXTREG NR_SPRITE_NUMBER_H34, A
    NEXTREG NR_SPRITE_ATTR3_H38, 0
    INC A
    JR .hide

; IX = entry. Emits the sprites of one entry.
NxDrawEntry:
    LD L, (IX+NX_E_GFX)
    LD H, (IX+NX_E_GFX+1)
    LD (nxG), HL
    INC HL
    LD A, (HL)                                  ; Width in bytes.
    LD (nxW), A
    INC HL
    LD A, (HL)                                  ; Height.
    LD (nxH), A
    OR A
    RET Z

    LD A, (IX+NX_E_INK)                         ; Colour for normal actors.
    LD (nxInk), A
    XOR A
    LD (nxRise), A

    XOR A
    LD (nxBand), A
.band
    ; Family (palette) of this band.
    LD A, (IX+NX_E_KIND)
    OR A
    JR Z, .normal
    CP 4
    JR Z, .flames
    CP NX_KIND_THRUST
    JR Z, .fire
    DEC A                                       ; Rocket module 0-2: band colour.
    ADD A, A
    LD HL, nxBand
    ADD A, (HL)
    LD E, A
    LD D, 0
    LD HL, nxRocketBand
    ADD HL, DE
    LD A, (HL)
    AND 7
    JR .family
.flames
    LD A, NX_SPR_FAMILY_FIRE
    JR .family
.normal
    BIT 3, (IX+NX_E_FLAGS)                      ; NX_F_EXPLOSION.
    JR Z, .ink
.fire                                           ; Explosions and the take-off fire.
    LD A, NX_SPR_FAMILY_FIRE
    BIT 1, (IX+NX_E_FLAGS)
    JR Z, .family
    LD A, (IX+NX_E_FLAGS)                       ; Fading: step 0 embers, 1-2 smoke that
    AND NX_F_STEP                               ; rises.
    RRCA
    RRCA
    RRCA
    RRCA
    LD E, A
    ADD A, A
    ADD A, A
    ADD A, E
    ADD A, 2                                    ; 2, 7, 12 pixels.
    LD (nxRise), A
    LD A, E
    OR A
    LD A, NX_SPR_FAMILY_EMBERS
    JR Z, .family
    LD A, NX_SPR_FAMILY_SMOKE
    JR .family
.ink
    LD A, (nxInk)
    OR A
    JR Z, .family                               ; Black: invisible.
    BIT 1, (IX+NX_E_FLAGS)
    JR Z, .family
    ADD A, NX_SPR_FAMILY_DIM
.family
    OR A
    JR Z, .nextBand
    RLCA
    RLCA
    RLCA
    RLCA
    LD (nxFamily), A

    ; Y = bottom + 32 - 7 - 8 * band.
    LD A, (nxBand)
    ADD A, A
    ADD A, A
    ADD A, A
    LD E, A
    LD A, (IX+NX_E_BOTTOM)
    ADD A, 32 - 7
    SUB E
    LD E, A
    LD A, (nxRise)
    NEG
    ADD A, E
    LD (nxY), A

    XOR A
    LD (nxCol), A
.column
    LD A, (nxMoveOnly)                          ; nxPat = pattern of this cell.
    OR A
    JR Z, .ensure
    LD A, (nxBand)                              ; Same bitmap: the pattern of the last draw.
    ADD A, A
    LD HL, nxCol
    ADD A, (HL)
    LD HL, (nxPatList)
    ADD A, L
    LD L, A
    ADC A, H
    SUB L
    LD H, A
    LD A, (HL)
    LD (nxPat), A
    CP $FF
    JR NZ, .patternOk                           ; None (the cell was not drawn): find it.
.ensure
    CALL NxEnsurePattern
.patternOk

    ; X = left + 16 * column + 32 (9 bit).
    LD A, (nxCol)
    RLCA
    RLCA
    RLCA
    RLCA
    ADD A, (IX+NX_E_LEFT)
    LD L, A
    LD H, 0
    RL H                                        ; Carry: left + 16 * column >= 256.
    LD DE, 32
    ADD HL, DE
    CALL NxEmit
    ; Partly beyond the right edge (X >= 256 + 32 - 15): the original wraps the row around.
    LD DE, 256 + 32 - 15
    OR A
    SBC HL, DE
    JR C, .noWrap
    ADD HL, DE
    LD H, 0                                     ; X - 256.
    CALL NxEmit
.noWrap
    LD A, (nxW)                                 ; Second column if wider than 2 bytes.
    CP 3
    JR C, .nextBand
    LD A, (nxCol)
    OR A
    JR NZ, .nextBand
    INC A
    LD (nxCol), A
    JR .column

.nextBand
    LD A, (nxBand)
    INC A
    LD (nxBand), A
    ADD A, A
    ADD A, A
    ADD A, A
    LD HL, nxH
    CP (HL)
    JP C, .band
    RET

; HL = X (9 bit), nxY, nxFamily, nxPat. Writes the next sprite's attributes.
NxEmit:
    PUSH BC
    LD A, (nxSprLimit)
    LD B, A
    LD A, (nxSprCount)
    CP B
    POP BC
    RET NC                                      ; All sprites of this entry used.
    INC A
    LD (nxSprCount), A
    LD A, L
    NEXTREG NR_SPRITE_ATTR0_H35, A              ; X.
    LD A, (nxY)
    NEXTREG NR_SPRITE_ATTR1_H36, A              ; Y.
    LD A, (nxFamily)
    OR H                                        ; X bit 8.
    NEXTREG NR_SPRITE_ATTR2_H37, A              ; Palette offset, no mirror/rotate.
    LD A, (nxPat)
    SRL A                                       ; Pattern / 2, carry = N6.
    PUSH AF
    OR %11000000                                ; Visible, attribute 4 used.
    NEXTREG NR_SPRITE_ATTR3_H38, A
    POP AF
    LD A, %10000000                             ; 4-bit pattern.
    JR NC, .n6
    LD A, %11000000                             ; 4-bit pattern, second half (N6).
.n6
    NEXTREG NR_SPRITE_ATTR4_INC_H79, A          ; Increments the sprite number.
    RET

;----------------------------------------------------------;
;                        Patterns                          ;
;----------------------------------------------------------;

; Buffers were rewritten: checksums of their content (part of the pattern cache key, so new
; content gets new patterns, the same content keeps them). Entries showing a changed buffer
; are drawn again.
NxBufferSums:
    DEC A
    LD (nxBufChanged), A
    LD HL, nxBufAddr
    LD IX, nxBufSum
    LD C, 0                                     ; Bit 0: a sum changed.
    LD B, NX_BUFFERS
.buffer
    PUSH BC
    LD E, (HL)
    INC HL
    LD D, (HL)
    INC HL
    PUSH HL
    EX DE, HL
    XOR A
    LD B, $33                                   ; Buffer size.
.byte
    RLCA
    ADD A, (HL)
    INC HL
    DJNZ .byte
    POP HL
    POP BC
    CP (IX+0)
    JR Z, .same
    LD (IX+0), A
    LD C, 1
.same
    INC IX
    DJNZ .buffer
    LD A, C
    OR A
    RET Z

    LD IX, nxEntries                            ; Redraw entries that show a buffer.
    LD HL, nxEntryLastG
    LD B, NX_SPR_ENTRIES
.entry
    INC HL
    LD A, (HL)                                  ; High byte.
    DEC HL
    CP buffers_aliens_R1 >> 8
    JR C, .next
    CP (buffers_item_4 >> 8) + 1
    JR NC, .next
    LD (HL), 0
    SET 2, (IX+NX_E_FLAGS)                      ; NX_F_DIRTY.
.next
    INC HL
    INC HL
    LD DE, NX_SPR_ENTRY_SIZE
    ADD IX, DE
    DJNZ .entry
    RET

; DE = bitmap. Returns A = checksum of its content if it is a buffer, else 0. Keeps DE.
NxKeySum:
    LD A, D
    CP buffers_aliens_R1 >> 8
    JR C, .none
    CP (buffers_item_4 >> 8) + 1
    JR NC, .none
    LD HL, nxBufAddr
    LD B, NX_BUFFERS
.find
    LD A, (HL)
    INC HL
    CP E
    JR NZ, .skip
    LD A, (HL)
    CP D
    JR Z, .found
.skip
    INC HL
    DJNZ .find
.none
    XOR A
    RET
.found
    LD A, NX_BUFFERS
    SUB B
    LD HL, nxBufSum
    ADD A, L
    LD L, A
    ADC A, H
    SUB L
    LD H, A
    LD A, (HL)
    RET

; Sets nxPat to the pattern that shows band nxBand, column nxCol of bitmap nxG (nxW, nxH) and
; adds it to the entry's patterns: looks it up in the cache, else generates it into a pattern
; that no entry uses, the oldest of the probed slots. Changes: A, BC, DE, HL, IY.
NxEnsurePattern:
    LD A, (nxBand)
    ADD A, A
    LD HL, nxCol
    ADD A, (HL)
    LD DE, (nxG)
    CALL NxKeySum
    LD (nxKeySumCur), A
    LD A, (nxBand)
    ADD A, A
    LD HL, nxCol
    ADD A, (HL)
    LD C, A                                     ; C = cell: band * 2 + column.

    ; First slot: (G low + 4 * G high + 21 * cell) & 127.
    LD A, D
    ADD A, A
    ADD A, A
    ADD A, E
    LD B, A
    LD A, C
    ADD A, A
    ADD A, A
    LD H, A                                     ; 4 * cell.
    ADD A, A
    ADD A, A
    ADD A, H
    ADD A, C                                    ; 21 * cell.
    ADD A, B
    AND NX_PAT_SLOTS - 1
    LD (nxSlot), A
    LD (nxFirstSlot), A

    ; Search the probed slots.
    CALL .slotAddress                           ; IY = cache entry, HL = reference count.
    LD B, NX_PAT_PROBES
.probe
    LD A, (IY+0)
    CP E
    JR NZ, .nextProbe
    LD A, (IY+1)
    CP D
    JR NZ, .nextProbe
    LD A, (IY+2)
    CP C
    JR NZ, .nextProbe
    LD A, (nxKeySumCur)
    CP (IY+4)
    JR NZ, .nextProbe
    INC (HL)                                    ; Found.
    LD A, (nxFrame)
    LD (IY+3), A
    LD A, (nxSlot)
    LD (nxPat), A
    JP .addToEntry
.nextProbe
    CALL .nextSlot
    DJNZ .probe

    ; Not found: the victim is the first empty probed slot, else the oldest one that no entry
    ; uses. If all are used: the next slot that no entry uses.
    LD A, (nxFirstSlot)
    LD (nxSlot), A
    CALL .slotAddress
    XOR A
    LD (nxVictimOk), A
    LD B, NX_PAT_PROBES
.victimProbe
    LD A, (HL)                                  ; Used by an entry: not a victim.
    OR A
    JR NZ, .nextVictim
    LD A, (IY+1)                                ; Age: frames since the last use, 255 empty.
    OR A
    LD A, $FF
    JR Z, .age
    LD A, (nxFrame)
    SUB (IY+3)
.age
    PUSH HL
    LD H, A
    LD A, (nxVictimOk)
    OR A
    JR Z, .take
    LD A, (nxVictimAge)
    CP H
    JR NC, .keep
.take
    LD A, H
    LD (nxVictimAge), A
    LD A, (nxSlot)
    LD (nxVictim), A
    LD A, 1
    LD (nxVictimOk), A
.keep
    POP HL
.nextVictim
    CALL .nextSlot
    DJNZ .victimProbe

    LD A, (nxVictimOk)
    OR A
    JR NZ, .victim
.scan
    CALL .nextSlot
    LD A, (HL)
    OR A
    JR NZ, .scan
    LD A, (nxSlot)
    LD (nxVictim), A
.victim
    LD A, (nxVictim)
    LD (nxSlot), A
    LD (nxPat), A
    CALL .slotAddress
    INC (HL)
    LD (IY+0), E
    LD (IY+1), D
    LD (IY+2), C
    LD A, (nxFrame)
    LD (IY+3), A
    LD A, (nxKeySumCur)
    LD (IY+4), A
    CALL .addToEntry
    JR .generate

.addToEntry                                     ; nxPatList[cell] = nxPat.
    LD HL, (nxPatList)
    LD A, L
    ADD A, C
    LD L, A
    ADC A, H
    SUB L
    LD H, A
    LD A, (nxPat)
    LD (HL), A
    RET

.nextSlot                                       ; Next slot, IY and HL follow (wrap at the end).
    LD A, (nxSlot)
    INC A
    AND NX_PAT_SLOTS - 1
    LD (nxSlot), A
    JR Z, .slotAddress
    INC HL
    PUSH DE
    LD DE, NX_PAT_SLOT_SIZE
    ADD IY, DE
    POP DE
    RET

.slotAddress                                    ; IY = nxPatCache + 8 * slot, HL = nxPatRef + slot.
    PUSH BC
    LD A, (nxSlot)
    LD L, A
    LD H, 0
    ADD HL, HL
    ADD HL, HL
    ADD HL, HL
    LD BC, nxPatCache
    ADD HL, BC
    PUSH HL
    POP IY
    LD A, (nxSlot)
    LD L, A
    LD H, 0
    LD BC, nxPatRef
    ADD HL, BC
    POP BC
    RET

.generate
    CALL NxIsExplosion                          ; Explosions: shaded from the centre.
    LD A, 0
    JR NZ, .radial
    INC A
.radial
    LD (nxRadial), A
    ; Select the pattern (4-bit: 128 bytes, slot = pattern / 2, bit 7 = second half).
    LD A, (nxPat)
    SRL A
    JR NC, .even
    OR %10000000
.even
    LD BC, PORT_SPRITE_SLOT_H303B
    OUT (C), A

    ; Shade scale for this height: 256 * 8 / height.
    LD A, (nxH)
    LD E, A
    LD D, 0
    LD HL, nxScale
    ADD HL, DE
    LD A, (HL)
    LD (nxScaleCur), A

    ; 8 rows top to bottom: data rows band * 8 + 7 down to band * 8.
    LD A, (nxBand)
    ADD A, A
    ADD A, A
    ADD A, A
    ADD A, 7
    LD B, 8
.row
    PUSH BC
    LD (nxRow), A
    CALL NxPatternRow
    POP BC
    LD A, (nxRow)
    DEC A
    DJNZ .row

    ; Rows 8-15 are empty.
    LD BC, 64 << 8 | PORT_SPRITE_PATTERN_H5B
    XOR A
.empty
    OUT (C), A
    DJNZ .empty
    RET

; Writes one pattern row (8 bytes, 16 pixels) for data row nxRow.
NxPatternRow:
    LD HL, nxH
    CP (HL)
    JR NC, .emptyRow
    LD H, A
    LD A, (nxRadial)
    OR A
    LD A, H
    JP NZ, NxRadialRow
    LD HL, nxH

    ; Bits of the row above (data row + 1), 0 if none.
    INC A
    LD BC, 0
    CP (HL)
    JR NC, .noAbove
    CALL NxRowBits
    LD B, D
    LD C, E
.noAbove
    PUSH BC
    LD A, (nxRow)
    CALL NxRowBits                              ; DE = bits of this row.
    POP BC

    ; Shade: 1 + (height - 1 - row) * scale / 256.
    PUSH DE
    LD A, (nxH)
    DEC A
    LD HL, nxRow
    SUB (HL)
    LD D, A
    LD A, (nxScaleCur)
    LD E, A
    MUL D, E
    LD A, D
    INC A
    LD (nxShade), A
    POP DE

    LD H, 8                                     ; 8 bytes, 2 pixels each.
.pair
    CALL NxPixel
    RLCA
    RLCA
    RLCA
    RLCA
    LD L, A
    CALL NxPixel
    OR L
    OUT (PORT_SPRITE_PATTERN_H5B), A
    DEC H
    JR NZ, .pair
    RET
.emptyRow
    LD BC, 8 << 8 | PORT_SPRITE_PATTERN_H5B
    XOR A
.zero
    OUT (C), A
    DJNZ .zero
    RET

; Next pixel: DE = bits of this row, BC = bits of the row above (both shifted left).
; Returns A = colour index: 0 empty, shade, or 9 for a pixel with nothing above it.
NxPixel:
    XOR A
    SLA C
    RL B                                        ; Carry = pixel above.
    RLA
    SLA E
    RL D                                        ; Carry = this pixel.
    JR NC, .none
    OR A
    JR NZ, .body
    LD A, 9                                     ; Top edge: highlight.
    RET
.body
    LD A, (nxShade)
    RET
.none
    XOR A
    RET

; A = data row (0 = bottom). Returns DE = the 16 pixels of column nxCol (D left byte).
NxRowBits:
    LD E, A
    LD A, (nxW)
    LD D, A
    MUL D, E                                    ; DE = row * width.
    LD HL, (nxG)
    ADD HL, DE
    INC HL                                      ; Skip the header.
    INC HL
    INC HL
    LD A, (nxCol)
    ADD A, A                                    ; Byte = column * 2.
    LD E, A
    LD D, 0
    ADD HL, DE
    LD A, (nxW)
    SUB E                                       ; Bytes left in the row.
    LD DE, 0
    RET Z
    RET C
    LD D, (HL)
    DEC A
    RET Z
    INC HL
    LD E, (HL)
    RET


; Explosion pattern row A (0-15 from the bottom): fire colour of each pixel by its distance
; from the centre of the 24x16 bitmap (nxRadTable).
NxRadialRow:
    CP 8                                        ; |dy|: rows 7 and 8 are the middle.
    JR NC, .upper
    LD B, A
    LD A, 7
    SUB B
    JR .dy
.upper
    SUB 8
.dy
    LD E, A
    LD D, 12
    MUL D, E
    LD HL, nxRadTable
    ADD HL, DE
    LD (nxRadRow), HL
    LD A, (nxRow)
    CALL NxRowBits                              ; DE = bits of this row.
    LD A, (nxCol)
    RLCA
    RLCA
    RLCA
    RLCA
    LD C, A                                     ; C = x in the bitmap.
    LD B, 8
.pair
    CALL .pixel
    RLCA
    RLCA
    RLCA
    RLCA
    LD L, A
    CALL .pixel
    OR L
    OUT (PORT_SPRITE_PATTERN_H5B), A
    DJNZ .pair
    RET
.pixel                                          ; A = colour of pixel x = C (DE = bits), C + 1.
    XOR A
    SLA E
    RL D
    JR NC, .none
    LD A, C                                     ; |dx|: columns 11 and 12 are the middle.
    CP 12
    JR NC, .right
    LD A, 11
    SUB C
    JR .dx
.right
    SUB 12
    CP 12
    JR C, .dx
    LD A, 11
.dx
    PUSH HL
    LD HL, (nxRadRow)
    ADD A, L
    LD L, A
    ADC A, H
    SUB L
    LD H, A
    LD A, (HL)
    POP HL
.none
    INC C
    RET

; Z if DE is an explosion bitmap. Keeps everything but the flags.
NxIsExplosion:
    PUSH HL
    LD HL, gfx_explosion_small
    OR A
    SBC HL, DE
    JR Z, .done
    LD HL, gfx_explosion_medium
    OR A
    SBC HL, DE
    JR Z, .done
    LD HL, gfx_explosion_big
    OR A
    SBC HL, DE
.done
    POP HL
    RET

; IX = exploding entry nxEntryIdx, after its cells. Sparks fly out of the centre and fall.
NxSparks:
    LD A, (nxEntryIdx)
    LD HL, nxExplStart
    ADD A, L
    LD L, A
    ADC A, H
    SUB L
    LD H, A
    LD A, (nxFrame)
    SUB (HL)                                    ; Age in frames.
    CP NX_SPARK_FRAMES
    RET NC
    LD (nxAge), A
    LD B, NX_SPR_FAMILY_FIRE << 4
    CP NX_SPARK_FRAMES / 2
    JR C, .family
    LD B, NX_SPR_FAMILY_EMBERS << 4
.family
    LD A, B
    LD (nxFamily), A
    LD A, NX_SPARK_PATTERN
    LD (nxPat), A
    LD A, (nxAge)                               ; Gravity: age * age / 32 pixels.
    LD D, A
    LD E, A
    MUL D, E
    LD A, E
    LD B, 5
.gravity
    SRL D
    RRA
    DJNZ .gravity
    LD (nxGravity), A

    LD HL, nxSparkVelocity
    LD B, NX_SPARKS
.spark
    PUSH BC
    LD A, (HL)                                  ; X = left + 11 + vx * age / 16 + 32.
    INC HL
    CALL .scale
    PUSH HL
    LD E, A
    ADD A, A
    SBC A, A
    LD D, A
    LD L, (IX+NX_E_LEFT)
    LD H, 0
    ADD HL, DE
    LD DE, 11 + 32
    ADD HL, DE
    LD (nxSparkX), HL
    POP HL
    LD A, (HL)                                  ; Y = bottom - 9 + vy * age / 16 + gravity
    INC HL                                      ;     + 32.
    CALL .scale
    PUSH HL
    LD E, A
    ADD A, A
    SBC A, A
    LD D, A
    LD L, (IX+NX_E_BOTTOM)
    LD H, 0
    ADD HL, DE
    LD A, (nxGravity)
    LD E, A
    LD D, 0
    ADD HL, DE
    LD DE, 32 - 9
    ADD HL, DE
    LD A, H                                     ; Off the screen (Y): no sprite.
    OR A
    JR NZ, .skip
    LD A, L
    LD (nxY), A
    LD HL, (nxSparkX)                           ; X 0-319, else no sprite.
    LD A, H
    CP 2
    JR NC, .skip
    OR A
    JR Z, .emit
    LD A, L
    CP 320 - 256
    JR NC, .skip
.emit
    CALL NxEmit
.skip
    POP HL
    POP BC
    DJNZ .spark
    RET
.scale                                          ; A = A (signed) * nxAge / 16.
    LD C, A
    BIT 7, A
    JR Z, .positive
    NEG
.positive
    LD D, A
    LD A, (nxAge)
    LD E, A
    MUL D, E
    LD A, E
    SRL D
    RRA
    SRL D
    RRA
    SRL D
    RRA
    SRL D
    RRA
    BIT 7, C
    RET Z
    NEG
    RET

; Fire colours flicker: every 2 frames one of 4 variants (nxFireFlicker), also the flames.
NxFireFlicker:
    LD A, (nxFrame)
    AND 1
    RET NZ
    LD A, R
    AND 3
    LD E, A
    LD D, 18
    MUL D, E
    LD HL, nxFireFlicker
    ADD HL, DE
    NEXTREG NR_PALETTE_CONTROL_H43, %0'010'0'0'0'0
    NEXTREG NR_PALETTE_INDEX_H40, NX_SPR_FAMILY_FIRE * 16 + 1
    LD B, 18
.colour
    LD A, (HL)
    INC HL
    NEXTREG NR_PALETTE_9BIT_H44, A
    DJNZ .colour
    RET

; IX = entry NX_CARRY_ENTRY. While Jetman carries the item, it is drawn at his position in
; every frame (the game moves it only in the actor loop, and at character columns).
NxCarried:
    BIT 0, (IX+NX_E_FLAGS)
    RET Z
    LD A, (rocket_module_state+$04)             ; Bit 1 carried, bit 2 dropped on the rocket.
    AND %110
    CP %010
    RET NZ
    LD L, (IX+NX_E_GFX)
    LD H, (IX+NX_E_GFX+1)
    LD A, (nxJetX)
    ADD A, (HL)                                 ; + X offset of the bitmap.
    CP (IX+NX_E_LEFT)
    JR Z, .y
    LD (IX+NX_E_LEFT), A
    SET 2, (IX+NX_E_FLAGS)
.y
    LD A, (nxEntries + NX_E_BOTTOM)             ; Jetman's bottom row.
    CP (IX+NX_E_BOTTOM)
    RET Z
    LD (IX+NX_E_BOTTOM), A
    SET 2, (IX+NX_E_FLAGS)
    RET
;----------------------------------------------------------;
;                        Helpers                           ;
;----------------------------------------------------------;

; IX = object. Returns HL = shadow entry, A = entry index, carry set if the object has none.
; Keeps DE.
NxEntryFromIX:
    PUSH DE
    PUSH IX
    POP HL
    LD A, H
    CP $5D
    JR NZ, .none
    LD A, L
    CP $88
    JR NC, .none
    RRCA
    RRCA
    RRCA
    AND $1F                                     ; Object index 0-16.
    LD L, A
    LD H, 0
    LD DE, nxObjectToEntry
    ADD HL, DE
    LD A, (HL)
    CP $FF
    JR Z, .none
    PUSH AF
    ADD A, A
    ADD A, A
    ADD A, A                                    ; Entry * 8.
    LD L, A
    LD H, 0
    LD DE, nxEntries
    ADD HL, DE
    POP AF
    POP DE
    OR A                                        ; Carry clear.
    RET
.none
    POP DE
    SCF
    RET

; HL = rocket entry, DE = bitmap. Moves HL to the module/flames entry of this bitmap.
NxRocketSub:
    PUSH DE
    PUSH HL
    LD HL, nxRocketGfx
.find
    LD A, (HL)
    INC HL
    OR (HL)
    JR Z, .notFound                             ; End of the table.
    DEC HL
    LD A, (HL)
    INC HL
    CP E
    JR NZ, .skip
    LD A, (HL)
    CP D
    JR Z, .found
.skip
    INC HL
    INC HL
    JR .find
.found
    INC HL
    LD A, (HL)                                  ; Entry offset.
    JR .add
.notFound
    XOR A
.add
    POP HL
    LD E, A
    LD D, 0
    ADD HL, DE
    POP DE
    RET

NxInvalidatePatterns:
    PUSH BC
    PUSH DE
    PUSH HL
    LD HL, nxPatCache
    LD DE, nxPatCache+1
    LD BC, NX_PAT_SLOTS * NX_PAT_SLOT_SIZE - 1
    LD (HL), 0
    LDIR
    LD HL, nxEntryLastG                         ; All patterns must be looked up again.
    LD B, NX_SPR_ENTRIES * 2
.lastG
    LD (HL), 0
    INC HL
    DJNZ .lastG
    LD HL, nxEntries
    LD DE, NX_SPR_ENTRY_SIZE
    LD B, NX_SPR_ENTRIES
.dirty
    SET 2, (HL)                                 ; NX_F_DIRTY.
    ADD HL, DE
    DJNZ .dirty
    POP HL
    POP DE
    POP BC
    RET

; Hides all hardware sprites.
NxHideAll:
    XOR A
    LD B, NX_SPR_MAX
.sprite
    NEXTREG NR_SPRITE_NUMBER_H34, A
    NEXTREG NR_SPRITE_ATTR3_H38, 0
    INC A
    DJNZ .sprite
    RET

;----------------------------------------------------------;
;                          Data                            ;
;----------------------------------------------------------;

; Object index ((address - $5D00) / 8) to shadow entry, $FF: not drawn.
nxObjectToEntry:
    DB 0                                        ; Jetman.
    DB $FF, $FF, $FF, $FF, $FF                  ; Laser beams (ULA), explosion sound.
    DB NX_SPR_ROCKET_ENTRY                      ; Rocket.
    DB 5, 6, 7                                  ; Rocket module/fuel, item, thruster smoke.
    DB 8, 9, 10, 11, 12, 13                     ; Aliens.
    DB 14                                       ; Jetman explosion.

; Rocket bitmaps: address, entry offset (module 0-2, flames).
nxRocketGfx:
    DW gfx_rocket_u3_bottom : DB 0 * NX_SPR_ENTRY_SIZE
    DW gfx_rocket_u3_middle : DB 1 * NX_SPR_ENTRY_SIZE
    DW gfx_rocket_u3_top    : DB 2 * NX_SPR_ENTRY_SIZE
    DW gfx_rocket_u1_bottom : DB 0 * NX_SPR_ENTRY_SIZE
    DW gfx_rocket_u1_middle : DB 1 * NX_SPR_ENTRY_SIZE
    DW gfx_rocket_u1_top    : DB 2 * NX_SPR_ENTRY_SIZE
    DW gfx_rocket_u5_bottom : DB 0 * NX_SPR_ENTRY_SIZE
    DW gfx_rocket_u5_middle : DB 1 * NX_SPR_ENTRY_SIZE
    DW gfx_rocket_u5_top    : DB 2 * NX_SPR_ENTRY_SIZE
    DW gfx_rocket_u4_bottom : DB 0 * NX_SPR_ENTRY_SIZE
    DW gfx_rocket_u4_middle : DB 1 * NX_SPR_ENTRY_SIZE
    DW gfx_rocket_u4_top    : DB 2 * NX_SPR_ENTRY_SIZE
    DW gfx_rocket_flames1   : DB 3 * NX_SPR_ENTRY_SIZE
    DW gfx_rocket_flames2   : DB 3 * NX_SPR_ENTRY_SIZE
    DW 0

; Shadow table: flags, bitmap (2), left, bottom, object, ink, kind.
nxEntries:
    DB 0, 0, 0, 0, 0, $00, 0, 0                 ; 0 Jetman.
    DB 0, 0, 0, 0, 0, $30, 0, 1                 ; 1 Rocket bottom module.
    DB 0, 0, 0, 0, 0, $30, 0, 2                 ; 2 Rocket middle module.
    DB 0, 0, 0, 0, 0, $30, 0, 3                 ; 3 Rocket top module.
    DB 0, 0, 0, 0, 0, $30, 0, 4                 ; 4 Rocket flames.
    DB 0, 0, 0, 0, 0, $38, 0, 0                 ; 5 Rocket module / fuel pod.
    DB 0, 0, 0, 0, 0, $40, 0, 0                 ; 6 Collectible item.
    DB 0, 0, 0, 0, 0, $48, 0, NX_KIND_THRUST    ; 7 Thruster: take-off fire and smoke.
    DB 0, 0, 0, 0, 0, $50, 0, 0                 ; 8-13 Aliens.
    DB 0, 0, 0, 0, 0, $58, 0, 0
    DB 0, 0, 0, 0, 0, $60, 0, 0
    DB 0, 0, 0, 0, 0, $68, 0, 0
    DB 0, 0, 0, 0, 0, $70, 0, 0
    DB 0, 0, 0, 0, 0, $78, 0, 0
    DB 0, 0, 0, 0, 0, $80, 0, 0            ; 14 Jetman explosion.

; Shade scale per bitmap height: min(255, 256 * 8 / height), shades 1-8 top to bottom.
nxScale:
    DB 0
.h = 1
    DUP 32
    IF 2048 / .h > 255
    DB 255
    ELSE
    DB 2048 / .h
    ENDIF
.h = .h + 1
    EDUP

nxRocketBand:   DS 8, $47                       ; Rocket colour per band, bottom first.
nxFrame:        DB 0                            ; Frame counter for nxPatCache.
nxSlot:         DB 0
nxVictim:       DB 0
nxVictimAge:    DB 0
nxSprCount:     DB 0                            ; Next sprite of the entry being drawn.
nxSprLimit:     DB 0                            ; ... and the first one of the next entry.
nxEntryIdx:     DB 0
nxPatList:      DW 0                            ; nxEntryPats of the entry being drawn.
nxVictimOk:     DB 0
nxFirstSlot:    DB 0
nxHookIdx:      DB 0                            ; NxActorUpdate: entry index.
nxHookFlags:    DB 0                            ; NxActorUpdate: new flags.
nxJetX:         DB 0                            ; Jetman X of his last draw.
nxExplStart:    DS NX_SPR_ENTRIES, 0            ; nxFrame when the explosion started.
nxAge:          DB 0
nxGravity:      DB 0
nxSparkX:       DW 0
nxRise:         DB 0                            ; Smoke rises (pixels).
nxRadial:       DB 0                            ; 1: generate an explosion pattern.
nxRadRow:       DW 0
; Spark velocities (vx, vy) in pixels per 16 frames, negative vy is up.
nxSparkVelocity:
    DB 22, -20, -22, -18, 10, -30, -12, -26
; Spark pattern, rows 0-2 (8 bytes = 16 pixels each): a star with a white-hot centre.
nxSparkGfx:
    DB $04, 0, 0, 0, 0, 0, 0, 0
    DB $49, $40, 0, 0, 0, 0, 0, 0
    DB $04, 0, 0, 0, 0, 0, 0, 0
nxKeySumCur:    DB 0                            ; NxKeySum of the bitmap being looked up.
nxBufChanged:   DB 0                            ; > 0: NxBufferSums in the next frames.
nxBufSum:       DS NX_BUFFERS, 0                ; Checksum per buffer.
nxBufAddr:
    DW buffers_aliens_R1, buffers_aliens_R2, buffers_aliens_L1, buffers_aliens_L2
    DW buffers_item_1, buffers_item_2, buffers_item_3, buffers_item_4
; Hardware sprites of each entry: from nxEntrySpr[n] to nxEntrySpr[n + 1] - 1. Jetman (entry
; 0) needs up to 9 (6 cells, 3 of them twice at the right edge), the others up to 8.
nxEntrySpr:
    DB 0
.n = 12
    DUP NX_SPR_ENTRIES
    DB .n
.n = .n + 8
    EDUP
    ASSERT .n - 8 <= NX_SPR_MAX
nxEntryEnd:                                     ; End of the sprites of the last draw.
    DB 0
.n = 12
    DUP NX_SPR_ENTRIES - 1
    DB .n
.n = .n + 8
    EDUP
nxMoveOnly:     DB 0                            ; 1: same bitmap, keep the patterns.
nxG:            DW 0                            ; Current bitmap, its width and height.
nxW:            DB 0
nxH:            DB 0
nxInk:          DB 0
nxBand:         DB 0
nxCol:          DB 0
nxPat:          DB 0
nxY:            DB 0
nxFamily:       DB 0
nxRow:          DB 0
nxShade:        DB 0
nxScaleCur:     DB 0
