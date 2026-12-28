;----------------------------------------------------------;
;           Hardware sprites (Next): large data            ;
;----------------------------------------------------------;
; Assembled at $C000 (bank 0, the game does not use it), see main.asm. The code is in
; nx_sprites.asm.

nxPatCache:     DS NX_PAT_SLOTS * NX_PAT_SLOT_SIZE ; Per pattern: bitmap (2 bytes, 0 = empty), cell,
                                                ; frame of the last use, NxKeySum.
nxEntryPats:    DS NX_SPR_ENTRIES * NX_SPR_CELLS, $FF ; Patterns shown by each entry, $FF none.
nxPatRef:       DS NX_PAT_SLOTS - 4, 0          ; Entries showing each pattern.
    DB $FF, $FF, $FF                            ; NX_EXHAUST_PATTERN: reserved (nx_exhaust.asm).
    DB $FF                                      ; NX_SPARK_PATTERN: reserved.
nxEntryLastG:   DS NX_SPR_ENTRIES * 2, 0        ; Bitmap of the last draw of each entry.

    INCLUDE "nx_sprite_palette.asm"
