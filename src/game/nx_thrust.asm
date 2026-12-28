;----------------------------------------------------------;
;            Jetman's take-off: fire and smoke (Next)      ;
;----------------------------------------------------------;
; When Jetman leaves a platform, the game animates the thruster object with the explosion
; bitmaps (small, medium, big, then the same again while it fades out). On the Next an
; explosion bitmap becomes a fireball with sparks, so the take-off looked like an explosion.
; The thruster entry (NX_THRUST_ENTRY, kind NX_KIND_THRUST) shows these bitmaps instead,
; on its own, faster timeline (nxThrustStages, about a third of a second, the game's animation
; takes longer and stays on the platform when Jetman flies off sideways):
;  - a jet of fire from the jetpack down to the platform, then a fireball along it (fire
;    colours: white-hot at the top, red at the bottom),
;  - a cloud of smoke that billows, rises and breaks up (embers, then smoke colours, see
;    NxDrawEntry), then nothing until the game's animation ends.
; The game logic and its timing stay the original ones, only the picture differs.
; The fire stands where Jetman took off, under his jetpack, to the pixel: the jetpack is on
; his back, at X + 3 when he faces right and X + 14 when he faces left (fly bitmaps).
; Assembled in bank 0 with the other Next data (main.asm).

NX_THRUST_ENTRY         = 7                     ; Shadow table entry of the thruster object.
NX_KIND_THRUST          = 5                     ; Its kind (NX_E_KIND).
NX_THRUST_CENTRE        = 12                    ; Nozzle column in the 24 pixel wide bitmaps.
NX_THRUST_RIGHT         = 3 - NX_THRUST_CENTRE  ; Bitmap left - X, facing right.
NX_THRUST_LEFT          = 14 - NX_THRUST_CENTRE ; ... facing left.
NX_THRUST_FLAGS         = nxEntries + NX_THRUST_ENTRY * NX_SPR_ENTRY_SIZE + NX_E_FLAGS
NX_THRUST_GFX           = nxEntries + NX_THRUST_ENTRY * NX_SPR_ENTRY_SIZE + NX_E_GFX

; NxActorUpdate, thruster entry: IX = thruster object (X = Jetman's X when he took off).
; A new take-off starts the timeline: returns NC, DE = first fire bitmap, B = left pixel.
; Else C: the game's frame is not shown (NxThrustTick draws the entry).
NxThrustUpdate:
    LD A, (nxThrustOn)
    OR A
    SCF
    RET NZ
    INC A
    LD (nxThrustOn), A
    XOR A
    LD (nxThrustStage), A
    LD A, (nxFrame)
    LD (nxThrustStart), A
    LD A, (jetman_motion)                       ; Under the jetpack.
    BIT 6, A                                    ; 0 = right, 1 = left.
    LD B, NX_THRUST_RIGHT & $FF
    JR Z, .side
    LD B, NX_THRUST_LEFT
.side
    LD A, (IX+$01)                              ; The bitmap moves in 2 pixel steps.
    AND $FE
    ADD A, B
    LD B, A
    LD DE, nxThrust1
    OR A                                        ; NC.
    RET

; Called by NxRenderSprites every frame (interrupt), before the entries are drawn: moves the
; take-off to the stage of its age.
NxThrustTick:
    LD A, (nxThrustOn)
    OR A
    RET Z
    LD A, (jetman_thruster_anim_state)          ; The game's animation ended: the next
    AND $3F                                     ; take-off can start.
    JR NZ, .running
    LD (nxThrustOn), A
    RET
.running
    LD A, (nxThrustStage)
    CP NX_THRUST_HIDDEN
    RET Z                                       ; Done.
    LD A, (nxFrame)
    LD HL, nxThrustStart
    SUB (HL)
    LD C, A                                     ; Age in frames.
    LD HL, nxThrustStages
    LD B, 0
.find
    LD A, C
    CP (HL)
    JR C, .found
    INC HL
    INC HL
    INC HL
    INC HL
    INC B
    JR .find
.found
    LD A, (nxThrustStage)
    CP B
    RET Z
    LD A, B
    LD (nxThrustStage), A
    INC HL
    LD A, (HL)
    LD (NX_THRUST_FLAGS), A
    INC HL
    LD E, (HL)
    INC HL
    LD D, (HL)
    LD (NX_THRUST_GFX), DE
    RET

nxThrustOn:     DB 0                            ; 1: a take-off is shown (or was, until the
                                                ; game's animation ends).
nxThrustStart:  DB 0                            ; nxFrame of the take-off.
nxThrustStage:  DB 0

; Stages: end (age in frames, 50 per second), entry flags, bitmap.
NX_SMOKE_STEP_1         = 1 << 4                ; NX_F_STEP: embers, then smoke that rises.
NX_SMOKE_STEP_2         = 2 << 4
nxThrustStages:
    DB 2, NX_F_VISIBLE | NX_F_DIRTY : DW nxThrust1
    DB 4, NX_F_VISIBLE | NX_F_DIRTY : DW nxThrust2
    DB 6, NX_F_VISIBLE | NX_F_DIRTY : DW nxThrust3
    DB 9, NX_F_VISIBLE | NX_F_DIRTY | NX_F_FADE : DW nxSmoke1
    DB 12, NX_F_VISIBLE | NX_F_DIRTY | NX_F_FADE | NX_SMOKE_STEP_1 : DW nxSmoke2
    DB 16, NX_F_VISIBLE | NX_F_DIRTY | NX_F_FADE | NX_SMOKE_STEP_2 : DW nxSmoke3
    DB 255, NX_F_DIRTY : DW nxSmoke3            ; Hidden.
NX_THRUST_HIDDEN        = 6

; Bitmaps in the game's format: X offset (not used), width in bytes, height, then the rows
; from the bottom up (so the pictures below are upside down).

; Fire 1: the jet from the nozzle reaches the platform.
nxThrust1:
    DB 0, 3, 8                                ; X offset, width (bytes), height.
    DG .......# #.####.# #.......
    DG ........ .######. ........
    DG ........ ..####.. ........
    DG ........ .######. ........
    DG ........ .######. ........
    DG ........ ..####.. ........
    DG ........ ..####.. ........
    DG ........ ...##... ........

; Fire 2: the jet blasts the platform.
nxThrust2:
    DB 0, 3, 12                                ; X offset, width (bytes), height.
    DG ..###.## ######## ####.##.
    DG ....#### .######. ####....
    DG ......## ######## ##......
    DG ........ .######. ........
    DG ........ ######## ........
    DG ........ .######. ........
    DG ........ .######. ........
    DG ........ ..####.. ........
    DG ........ .######. ........
    DG ........ .######. ........
    DG ........ ..####.. ........
    DG ........ ..####.. ........

; Fire 3: a fireball spreads along the platform.
nxThrust3:
    DB 0, 3, 16                                ; X offset, width (bytes), height.
    DG .#####.# ###.##.# #####.#.
    DG ###.#### ######## #######.
    DG .####### .####### #######.
    DG ..###### ####.### ######..
    DG ....#### ##.####. #####...
    DG .....##. ######## .##.....
    DG .......# ######## #.......
    DG ........ #######. ........
    DG ........ ######## ........
    DG ........ .######. ........
    DG ........ .######. ........
    DG ........ ..####.. ........
    DG ........ .######. ........
    DG ........ ..####.. ........
    DG ........ ..####.. ........
    DG ........ ...##... ........

; Smoke 1: a cloud over the platform.
nxSmoke1:
    DB 0, 3, 10                                ; X offset, width (bytes), height.
    DG ...####. ..###... ####....
    DG ..###### .####.## ######..
    DG .###.### ######## #######.
    DG .####### ######## ########
    DG ..###### ####.### ######..
    DG ...##### ##.##### ####.#..
    DG ....###. ######## ##.##...
    DG .......# ######## ##......
    DG ........ ######## ........
    DG ........ ..####.. ........

; Smoke 2: the cloud billows.
nxSmoke2:
    DB 0, 3, 11                                ; X offset, width (bytes), height.
    DG ....##.. ...###.. ...#....
    DG ...####. ##.##### ..###...
    DG ..###### ######## .#####..
    DG .######. ######## .######.
    DG ######## ######## #######.
    DG .###.### ####.### ######..
    DG ..###### ######## #######.
    DG ...##### #.###### ######..
    DG ....#### ######.# ######..
    DG .....### ####.### ####....
    DG .......# ###....# ##......

; Smoke 3: the cloud breaks up.
nxSmoke3:
    DB 0, 3, 10                                ; X offset, width (bytes), height.
    DG ........ .###.... ........
    DG ..###... #####... ........
    DG .#####.. .###.... .####...
    DG .####... ........ ######..
    DG ..##.... ..#####. .#####..
    DG ........ .####### ..###...
    DG ...####. .####### #..#....
    DG ..###### ..###### .####...
    DG ...##### ...####. .####...
    DG ....###. ........ ..##....
