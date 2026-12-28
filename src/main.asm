;----------------------------------------------------------;
;                 Jetpac Next patch (Next)                 ;
;----------------------------------------------------------;
; Lists the files in the current folder. The user selects an original Jetpac tape or snapshot
; (.tzx, .tap, .z80, .sna); the patch checks that it holds the supported edition and writes
; Jetpac.nex: the Next version (data/template.nex) with the game code of that file.
; tools/patch.py does the same on a PC.
;
; Memory: ROM at $0000 (font, esxDOS calls), screen and variables in bank 5, code at $8000.
; Slot 5 ($A000-$BFFF) and slots 6-7 ($C000-$FFFF) are windows to the banks:
;   banks 20-22  template NEX banks 5, 2, 0 (the patch fills them in, then writes them),
;   bank 23      image: $4000-$7FFF of the file, like loading it would leave it.

    DEVICE ZXSPECTRUMNEXT

NR_TURBO_H07            = $07
NR_MMU5_H55             = $55
NR_MMU6_H56             = $56
NR_MMU7_H57             = $57
PORT_PAGING_H7FFD       = $7FFD
PORT_PLUS3_PAGING_H1FFD = $1FFD

ESX                     = $08                   ; RST: esxDOS call, the function follows.
F_OPEN                  = $9A
F_CLOSE                 = $9B
F_READ                  = $9D
F_WRITE                 = $9E
F_OPENDIR               = $A3
F_READDIR               = $A4
ESX_DRIVE               = '*'                   ; Default drive.
ESX_READ                = $01
ESX_WRITE_NEW           = $0E                   ; Write, create or truncate.
ESX_DIR_LFN             = $10                   ; F_OPENDIR: long file names (NextZXOS).
ATTR_DIR                = $10                   ; MS-DOS attribute: folder.

TEMPLATE_BANK           = 20                    ; Banks 20-22: NEX banks 5, 2, 0.
IMAGE_PAGE              = 23 * 2                ; 8K pages 46 ($4000), 47 ($6000).
BANK5_CODE_PAGE         = TEMPLATE_BANK * 2 + 1 ; NEX bank 5, $6000-$7FFF.
BANK0_LOW_PAGE          = (TEMPLATE_BANK + 2) * 2 ; NEX bank 0, $C000-$DFFF.
BANK0_HIGH_PAGE         = BANK0_LOW_PAGE + 1    ; NEX bank 0, $E000-$FFFF.
WINDOW5                 = $A000                 ; Slot 5.
IMAGE                   = $C000                 ; Image at slots 6-7: address + $8000.
SCREEN_SIZE             = 6912
NEX_HEADER_SIZE         = 512

ROM_FONT                = $3D00                 ; Character 32.
SCREEN                  = $4000
ATTRS                   = $5800
ATTR_TEXT               = %01000111             ; Bright white on black.
ATTR_TITLE              = %01000110             ; Bright yellow.
ATTR_SELECT             = %01111000             ; Bright black on white.
ATTR_OK                 = %01000100             ; Bright green.
ATTR_ERROR              = %01000010             ; Bright red.
ATTR_INFO               = %01000101             ; Bright cyan.

LIST_TOP                = 4                     ; Screen row of the first file.
LIST_ROWS               = 9
INFO_ROW                = 14                    ; Help below the list, 4 rows.
LIST_MAX                = 64                    ; Files kept.
NAME_SIZE               = 128                   ; Longer names are skipped.
STATUS_ROW              = 21

    ORG $5B00                                   ; Bank 5, after the screen.
stackBottom:    DS 255
stackTop:       DB 0
fileNames:      EQU $6000                       ; LIST_MAX * NAME_SIZE = $2000.

    ORG $8000
Start:
    DI
    LD SP, stackTop
    NEXTREG NR_TURBO_H07, 3                     ; 28 MHz.
    LD BC, PORT_PLUS3_PAGING_H1FFD              ; 48K ROM (font at $3D00), bank 0 at $C000.
    LD A, %00000100
    OUT (C), A
    LD BC, PORT_PAGING_H7FFD
    LD A, %00010000
    OUT (C), A
    LD IY, $5C3A                                ; For the ROM interrupt routine.
    IM 1
    EI
    XOR A
    OUT ($FE), A                                ; Black border.
    CALL SplashOn                               ; Raster bars and scroller below the screen.
    CALL ReadFolder

.screen
    CALL DrawScreen
.list
    CALL DrawList
.key
    CALL WaitKey
    CP 'U'
    JR Z, .up
    CP 'D'
    JR Z, .down
    CP 'E'
    JR NZ, .key
    LD A, (fileCount)
    OR A
    JR Z, .key
    CALL PatchSelected
    JR .list
.up
    LD A, (selected)
    OR A
    JR Z, .key
    DEC A
    LD (selected), A
    JR .list
.down
    LD A, (fileCount)
    LD B, A
    LD A, (selected)
    INC A
    CP B
    JR NC, .key
    LD (selected), A
    JR .list

;----------------------------------------------------------;
;                          Screen                          ;
;----------------------------------------------------------;
DrawScreen:
    LD HL, SCREEN                               ; Clear.
    LD DE, SCREEN + 1
    LD BC, 6144 - 1
    LD (HL), 0
    LDIR
    LD HL, ATTRS
    LD DE, ATTRS + 1
    LD BC, 768 - 1
    LD (HL), ATTR_TEXT
    LDIR
    LD BC, $0000
    LD HL, txtTitle
    LD A, ATTR_TITLE
    CALL PrintAt
    LD BC, $0200
    LD HL, txtSelect
    LD A, ATTR_TEXT
    CALL PrintAt
    LD BC, $1300
    LD HL, txtKeys
    LD A, ATTR_TEXT
    CALL PrintAt
    LD HL, txtInfo                              ; Help: 4 rows from INFO_ROW.
    LD B, INFO_ROW
.info
    PUSH BC
    LD C, 0
    LD A, ATTR_INFO
    CALL PrintAt
    INC HL                                      ; After the 0.
    POP BC
    INC B
    LD A, B
    CP INFO_ROW + 4
    JR NZ, .info
    RET

; The file list, scrolled so that the selected file is visible.
DrawList:
    LD A, (fileCount)
    OR A
    JR NZ, .files
    LD BC, LIST_TOP << 8
    LD HL, txtNoFiles
    LD A, ATTR_ERROR
    JP PrintAt
.files
    LD A, (selected)                            ; Selected above the list: first = it.
    LD HL, listFirst
    CP (HL)
    JR NC, .notAbove
    LD (HL), A
.notAbove
    SUB LIST_ROWS - 1                           ; Below: first = selected - LIST_ROWS + 1.
    JR C, .rows
    CP (HL)
    JR C, .rows
    LD (HL), A
.rows
    XOR A
    LD (listRow), A
.row
    LD A, (listRow)
    ADD A, LIST_TOP
    LD B, A
    CALL ClearRow
    LD A, (listFirst)
    LD HL, listRow
    ADD A, (HL)
    LD (listFile), A
    LD HL, fileCount
    CP (HL)
    JR NC, .next                                ; No more files.
    CALL FileName
    LD A, (listRow)
    ADD A, LIST_TOP
    LD B, A
    LD C, 1
    LD A, (selected)
    LD D, A
    LD A, (listFile)
    CP D
    LD A, ATTR_TEXT
    JR NZ, .print
    LD A, ATTR_SELECT
.print
    CALL PrintAt
.next
    LD HL, listRow
    INC (HL)
    LD A, (HL)
    CP LIST_ROWS
    JR NZ, .row
    RET

; Row B cleared, white on black.
ClearRow:
    PUSH BC
    LD C, 0
    CALL ScreenAddr
    LD C, 8
.line
    PUSH HL
    LD B, 32
.byte
    LD (HL), 0
    INC L
    DJNZ .byte
    POP HL
    INC H
    DEC C
    JR NZ, .line
    POP BC
    PUSH BC
    LD C, 0
    CALL AttrAddr
    LD B, 32
.attr
    LD (HL), ATTR_TEXT
    INC L
    DJNZ .attr
    POP BC
    RET

; Status lines: HL = first text (attribute A), DE = second text (0: none).
Status:
    LD (statusText), HL
    LD (statusText2), DE
    LD (statusAttr), A
    LD B, STATUS_ROW
    CALL ClearRow
    LD B, STATUS_ROW + 1
    CALL ClearRow
    LD HL, (statusText)
    LD BC, STATUS_ROW << 8
    LD A, (statusAttr)
    CALL PrintAt
    LD HL, (statusText2)
    LD A, H
    OR L
    RET Z
    LD BC, (STATUS_ROW + 1) << 8
    LD A, ATTR_TEXT
    JP PrintAt

; Prints the text HL (0 ends it) at row B, column C, attribute A, up to the end of the row.
PrintAt:
    LD (printAttr), A
.char
    LD A, (HL)
    OR A
    RET Z
    LD A, C
    CP 32
    RET NC
    LD A, (HL)
    INC HL
    PUSH HL
    PUSH BC
    CALL PrintChar
    POP BC
    POP HL
    INC C
    JR .char

; Character A at row B, column C with printAttr.
PrintChar:
    CP ' '
    JR C, .other
    CP $80
    JR C, .ok
.other
    LD A, '?'
.ok
    PUSH BC
    SUB ' '
    LD L, A
    LD H, 0
    ADD HL, HL
    ADD HL, HL
    ADD HL, HL
    LD DE, ROM_FONT
    ADD HL, DE
    EX DE, HL                                   ; DE = character.
    CALL ScreenAddr
    LD B, 8
.line
    LD A, (DE)
    LD (HL), A
    INC DE
    INC H
    DJNZ .line
    POP BC
    CALL AttrAddr
    LD A, (printAttr)
    LD (HL), A
    RET

; HL = screen address of row B, column C.
ScreenAddr:
    LD A, B
    AND %00011000
    OR $40
    LD H, A
    LD A, B
    AND %00000111
    RRCA
    RRCA
    RRCA
    OR C
    LD L, A
    RET

; HL = attribute address of row B, column C.
AttrAddr:
    LD L, B
    LD H, 0
    ADD HL, HL
    ADD HL, HL
    ADD HL, HL
    ADD HL, HL
    ADD HL, HL
    LD A, C
    ADD A, L
    LD L, A
    LD A, H
    ADC A, ATTRS >> 8
    LD H, A
    RET

;----------------------------------------------------------;
;                         Keyboard                         ;
;----------------------------------------------------------;
; Waits until no key is pressed, then for one of: up (Q, 7, cursor up), down (A, 6, cursor
; down), ENTER. Returns A = 'U', 'D' or 'E'. Runs the border effect once per frame.
WaitKey:
    CALL SplashFrame
    XOR A
    IN A, ($FE)
    CPL
    AND $1F
    JR NZ, WaitKey
.wait
    CALL SplashFrame
    LD A, $FB                                   ; Q.
    IN A, ($FE)
    BIT 0, A
    LD A, 'U'
    RET Z
    LD A, $FD                                   ; A.
    IN A, ($FE)
    BIT 0, A
    LD A, 'D'
    RET Z
    LD A, $EF                                   ; 6 (down), 7 (up), also with CAPS SHIFT.
    IN A, ($FE)
    BIT 3, A
    LD C, 'U'
    JR Z, .key
    BIT 4, A
    LD C, 'D'
    JR Z, .key
    LD A, $BF                                   ; ENTER.
    IN A, ($FE)
    BIT 0, A
    LD A, 'E'
    RET Z
    JR .wait
.key
    LD A, C
    RET

;----------------------------------------------------------;
;                          Folder                          ;
;----------------------------------------------------------;
; fileNames, fileCount: the files of the current folder (not folders, not hidden ones).
ReadFolder:
    XOR A
    LD (fileCount), A
    LD (selected), A
    LD (listFirst), A
    LD A, ESX_DRIVE
    LD IX, txtFolder
    LD HL, txtFolder
    LD B, ESX_DIR_LFN
    RST ESX : DB F_OPENDIR
    RET C
    LD (dirHandle), A
.entry
    LD A, (dirHandle)
    LD IX, dirEntry
    LD HL, dirEntry
    RST ESX : DB F_READDIR
    JR C, .done
    OR A
    JR Z, .done
    LD A, (dirEntry)                            ; Attributes.
    AND ATTR_DIR
    JR NZ, .entry
    LD A, (dirEntry + 1)
    CP '.'                                      ; Hidden (also "." and "..").
    JR Z, .entry
    LD HL, dirEntry + 1                         ; Name length.
    LD BC, 0
.length
    LD A, (HL)
    INC HL
    INC BC
    OR A
    JR NZ, .length
    LD A, B                                     ; BC = length with the 0.
    OR A
    JR NZ, .entry
    LD A, C
    CP NAME_SIZE + 1
    JR NC, .entry
    LD A, (fileCount)
    CP LIST_MAX
    JR NC, .done
    CALL FileName
    EX DE, HL
    LD HL, dirEntry + 1
    LDIR
    LD HL, fileCount
    INC (HL)
    JR .entry
.done
    LD A, (dirHandle)
    RST ESX : DB F_CLOSE
    RET

; HL = name of file A.
FileName:
    LD H, 0
    LD L, A
    ADD HL, HL                                  ; * NAME_SIZE (128).
    ADD HL, HL
    ADD HL, HL
    ADD HL, HL
    ADD HL, HL
    ADD HL, HL
    ADD HL, HL
    LD DE, fileNames
    ADD HL, DE
    RET

;----------------------------------------------------------;
;                          Patch                           ;
;----------------------------------------------------------;
PatchSelected:
    LD HL, txtReading
    LD DE, 0
    LD A, ATTR_TEXT
    CALL Status
    LD A, (selected)
    CALL FileName
    LD (fileNamePtr), HL
    CALL FileType                               ; A = loader number, or NC: unknown.
    JR C, .known
    LD HL, txtNotGame
    LD DE, txtFormats
    JP .error
.known
    LD (loader), A
    CALL ClearImage
    LD HL, (fileNamePtr)
    LD IX, (fileNamePtr)
    LD A, ESX_DRIVE
    LD B, ESX_READ
    RST ESX : DB F_OPEN
    JR NC, .opened
    LD HL, txtCannotRead
    LD DE, 0
    JR .error
.opened
    LD (fileHandle), A
    XOR A
    LD (inLeft), A
    LD (inLeft + 1), A
    LD (inEof), A
    LD (pushed), A
    LD (screenLoaded), A
    LD A, (loader)
    ADD A, A
    LD HL, loaders
    ADD HL, A
    LD A, (HL)
    INC HL
    LD H, (HL)
    LD L, A
    CALL .callHL
    PUSH AF
    LD A, (fileHandle)
    RST ESX : DB F_CLOSE
    POP AF
    JR NC, .loaded
    LD HL, txtCannotRead
    LD DE, txtDamaged
    JR .error
.loaded
    CALL FindCode                               ; C: the supported edition, A = shift.
    JR C, .found
    LD HL, txtNotGame
    LD DE, txtOtherEdition
    JR .error
.found
    LD (codeShift), A
    CALL FillTemplate
    CALL WriteNex
    JR NC, .written
    LD HL, txtCannotWrite
    LD DE, 0
    JR .error
.written
    LD HL, txtDone
    LD DE, txtDone2
    LD A, ATTR_OK
    JP Status
.error
    LD A, ATTR_ERROR
    JP Status
.callHL
    JP (HL)

; By the extension of the name (fileNamePtr): C and A = loader number, else NC.
FileType:
    LD HL, (fileNamePtr)
    LD DE, 0                                    ; DE = last '.'.
.find
    LD A, (HL)
    OR A
    JR Z, .end
    CP '.'
    JR NZ, .nextChar
    LD D, H
    LD E, L
.nextChar
    INC HL
    JR .find
.end
    LD A, D
    OR E
    RET Z                                       ; NC: no extension.
    INC DE
    LD HL, extensions
    LD C, 0
.ext
    LD A, (HL)
    OR A
    RET Z                                       ; NC: unknown.
    PUSH DE
    PUSH HL
    LD B, 4                                     ; 3 letters and the 0.
.cmp
    LD A, (DE)
    CP 'a'
    JR C, .upper
    CP 'z' + 1
    JR NC, .upper
    SUB 'a' - 'A'
.upper
    CP (HL)
    JR NZ, .differ
    INC DE
    INC HL
    DJNZ .cmp
    POP HL
    POP DE
    LD A, C
    SCF
    RET
.differ
    POP HL
    POP DE
    LD A, L
    ADD A, 4
    LD L, A
    LD A, H
    ADC A, 0
    LD H, A
    INC C
    JR .ext

; The image ($4000-$7FFF of the file) at slots 6-7, cleared.
ClearImage:
    NEXTREG NR_MMU6_H56, IMAGE_PAGE
    NEXTREG NR_MMU7_H57, IMAGE_PAGE + 1
    LD HL, IMAGE
    LD DE, IMAGE + 1
    LD BC, $4000 - 1
    LD (HL), 0
    LDIR
    RET

; Game code at $6000 (shift 0) or $6004 (shift 4)? C and A = shift, else NC.
FindCode:
    XOR A
    CALL CodeCrc
    LD DE, PI_CRC
    OR A
    SBC HL, DE
    LD A, 0
    SCF
    RET Z
    LD A, 4
    CALL CodeCrc
    LD DE, PI_CRC
    OR A
    SBC HL, DE
    LD A, 4
    SCF
    RET Z
    OR A
    RET

; HL = CRC-16/CCITT-FALSE of the code (PI_CODE_START to PI_CODE_END, shifted by A) without the
; bytes piVolatile.
CodeCrc:
    LD (crcShift), A
    LD HL, $FFFF
    LD (crc), HL
    LD DE, PI_CODE_START
.byte
    PUSH DE
    LD HL, piVolatile                           ; Skip it?
.volatile
    LD A, (HL)
    INC HL
    LD B, (HL)
    INC HL
    LD C, A
    OR B
    JR Z, .use
    LD A, C
    CP E
    JR NZ, .volatile
    LD A, B
    CP D
    JR NZ, .volatile
    JR .next
.use
    LD A, (crcShift)
    ADD DE, A
    LD A, D
    ADD A, (IMAGE >> 8) - $40                     ; Address in the image.
    LD D, A
    LD A, (DE)
    LD HL, (crc)
    XOR H
    LD H, A
    LD B, 8
.bit
    ADD HL, HL
    JR NC, .noXor
    LD A, H
    XOR $10
    LD H, A
    LD A, L
    XOR $21
    LD L, A
.noXor
    DJNZ .bit
    LD (crc), HL
.next
    POP DE
    INC DE
    LD HL, PI_CODE_END
    OR A
    SBC HL, DE
    JR NZ, .byte
    LD HL, (crc)
    RET

; The template banks get the game code of the image and its loading screen (if any).
FillTemplate:
    NEXTREG NR_MMU5_H55, BANK5_CODE_PAGE        ; NEX bank 5, $6000-$7FFF.
    LD IX, piCopy
.run
    LD E, (IX+0)                                ; Address.
    LD D, (IX+1)
    LD C, (IX+2)                                ; Length.
    LD B, (IX+3)
    LD A, D
    OR E
    JR Z, .screen
    LD A, (codeShift)
    LD H, D
    LD L, E
    ADD HL, A
    LD A, H
    ADD A, (IMAGE >> 8) - $40
    LD H, A                                     ; HL = image.
    LD A, D
    ADD A, (WINDOW5 >> 8) - $60
    LD D, A                                     ; DE = template.
    LDIR
    LD DE, 4
    ADD IX, DE
    JR .run
.screen
    NEXTREG NR_MMU5_H55, BANK0_HIGH_PAGE        ; nxSplash.
    LD HL, IMAGE                                ; Screen of the image ($4000).
    LD DE, WINDOW5 + PI_SPLASH - $E000
    LD BC, SCREEN_SIZE
    LD A, (screenLoaded)
    OR A
    JR NZ, .copy
    LD H, D                                     ; None: zeros.
    LD L, E
    LD (HL), 0
    INC DE
    DEC BC
.copy
    LDIR
    NEXTREG NR_MMU5_H55, BANK0_LOW_PAGE         ; nxSplashOn.
    LD A, (screenLoaded)
    LD (WINDOW5 + PI_SPLASH_ON - $C000), A
    RET

; Writes Jetpac.nex: header, template banks. NC: done.
WriteNex:
    LD A, ESX_DRIVE
    LD IX, txtOutput
    LD HL, txtOutput
    LD B, ESX_WRITE_NEW
    RST ESX : DB F_OPEN
    RET C
    LD (fileHandle), A
    LD IX, nexHeader
    LD BC, NEX_HEADER_SIZE
    CALL .write
    JR C, .close
    LD A, TEMPLATE_BANK * 2
.bank
    PUSH AF
    NEXTREG NR_MMU6_H56, A
    INC A
    NEXTREG NR_MMU7_H57, A
    LD IX, $C000
    LD BC, $4000
    CALL .write
    POP BC
    JR C, .close
    LD A, B
    ADD A, 2
    CP (TEMPLATE_BANK + 3) * 2
    JR NZ, .bank
.close
    PUSH AF
    LD A, (fileHandle)
    RST ESX : DB F_CLOSE
    POP AF
    RET
.write                                          ; IX, BC: C if not all written.
    PUSH BC
    LD A, (fileHandle)
    PUSH IX
    POP HL
    RST ESX : DB F_WRITE
    POP HL
    RET C
    OR A
    SBC HL, BC
    RET Z
    SCF
    RET

;----------------------------------------------------------;
;                       File input                         ;
;----------------------------------------------------------;
; A = next byte of the file, C at the end (then A = 0).
GetByte:
    LD A, (pushed)                              ; A byte put back?
    OR A
    JR Z, .read
    XOR A
    LD (pushed), A
    LD A, (pushedByte)
    OR A                                        ; NC.
    RET
.read
    PUSH HL
    LD HL, (inLeft)
    LD A, H
    OR L
    JR NZ, .have
    LD A, (inEof)
    OR A
    JR NZ, .eof
    PUSH BC
    PUSH DE
    PUSH IX
    LD A, (fileHandle)
    LD IX, inBuffer
    LD HL, inBuffer
    LD BC, IN_BUFFER_SIZE
    RST ESX : DB F_READ
    POP IX
    POP DE
    JR C, .readError
    LD H, B
    LD L, C
    POP BC
    LD A, H
    OR L
    JR Z, .setEof
    LD (inLeft), HL
    LD HL, inBuffer
    LD (inPtr), HL
    LD HL, (inLeft)
.have
    DEC HL
    LD (inLeft), HL
    LD HL, (inPtr)
    LD A, (HL)
    INC HL
    LD (inPtr), HL
    POP HL
    OR A
    RET
.readError
    POP BC
.setEof
    LD A, 1
    LD (inEof), A
.eof
    POP HL
    XOR A
    SCF
    RET

; Puts A back: GetByte returns it again.
PutBack:
    LD (pushedByte), A
    LD A, 1
    LD (pushed), A
    RET

; Skips the next CDE bytes (24-bit). C at the end of the file.
Skip:
    LD A, C
    OR D
    OR E
    RET Z
    CALL GetByte
    RET C
    LD A, E
    SUB 1
    LD E, A
    LD A, D
    SBC A, 0
    LD D, A
    LD A, C
    SBC A, 0
    LD C, A
    JR Skip

; Reads BC bytes to (DE). C at the end of the file.
ReadTo:
    LD A, B
    OR C
    RET Z
    CALL GetByte
    RET C
    LD (DE), A
    INC DE
    DEC BC
    JR ReadTo

; A = byte for address HL of the Spectrum, kept if in $4000-$7FFF. HL + 1. Keeps A, BC, DE.
Store:
    PUSH DE
    LD E, A
    LD A, H
    SUB $40
    CP $40
    JR NC, .out
    ADD A, IMAGE >> 8
    LD D, H
    LD H, A
    LD (HL), E
    LD H, D
.out
    LD A, E
    POP DE
    INC HL
    RET

; Loads BC bytes of the file at address HL of the Spectrum. C at the end of the file.
LoadBytes:
    LD A, B
    OR C
    RET Z
    CALL GetByte
    RET C
    CALL Store
    DEC BC
    JR LoadBytes

;----------------------------------------------------------;
;                        Loaders                           ;
;----------------------------------------------------------;
; Each: reads the file, fills the image. C if the file is damaged.

; One tape block of CDE bytes (flag, data, checksum): a header remembers where the next
; data goes, the data of a code block is loaded there.
TapeBlock:
    LD A, C                                     ; Empty, or longer than 64K: skip it.
    OR A
    JP NZ, Skip
    LD A, D
    OR E
    RET Z
    CALL GetByte
    RET C
    DEC DE
    OR A
    JR NZ, .data
    LD A, D                                     ; Header: 18 more bytes.
    OR A
    JR NZ, .skip
    LD A, E
    CP 18
    JR NZ, .skip
    PUSH DE
    LD DE, tapeHeader
    LD BC, 18
    CALL ReadTo
    POP DE
    RET C
    LD A, (tapeHeader)                          ; Type 3: code.
    CP 3
    LD A, 1
    JR Z, .header
    XOR A
.header
    LD (tapeCode), A
    RET
.data
    INC A                                       ; Flag $FF: data.
    JR NZ, .skip
    LD A, (tapeCode)
    OR A
    JR Z, .skip
    XOR A
    LD (tapeCode), A
    LD A, D                                     ; Data = block - flag - checksum.
    OR E
    RET Z
    DEC DE
    PUSH DE
    LD HL, (tapeHeader + 13)                    ; Start address.
    LD B, D
    LD C, E
    CALL LoadBytes
    POP DE
    RET C
    LD HL, (tapeHeader + 13)                    ; The screen?
    LD BC, SCREEN
    OR A
    SBC HL, BC
    JR NZ, .checksum
    LD HL, SCREEN_SIZE
    SBC HL, DE
    JR NZ, .checksum
    LD A, 1
    LD (screenLoaded), A
.checksum
    LD DE, 1
.skip
    LD C, 0
    JP Skip

LoadTap:
.block
    CALL GetByte                                ; Length.
    CCF
    RET NC                                      ; End of the file: done.
    LD E, A
    CALL GetByte
    RET C
    LD D, A
    LD C, 0
    CALL TapeBlock
    RET C
    JR .block

LoadTzx:
    LD DE, tapeHeader                           ; "ZXTape!", $1A, version.
    LD BC, 10
    CALL ReadTo
    RET C
    LD HL, tzxSignature
    LD DE, tapeHeader
    LD B, 8
.signature
    LD A, (DE)
    CP (HL)
    SCF
    RET NZ
    INC HL
    INC DE
    DJNZ .signature
.block
    CALL GetByte                                ; Block ID.
    CCF
    RET NC                                      ; End of the file: done.
    LD HL, tzxBlocks
.find
    LD B, (HL)                                  ; ID, kind, header bytes, length bytes,
    INC HL                                      ; length offset, length factor.
    LD C, B
    INC C
    SCF
    RET Z                                       ; $FF: not supported.
    CP B
    JR Z, .found
    LD DE, 5
    ADD HL, DE
    JR .find
.found
    LD A, (HL)                                  ; Kind: 0 skip, 1 data.
    LD (tzxKind), A
    INC HL
    LD C, (HL)                                  ; Fixed bytes before the data.
    INC HL
    LD B, (HL)                                  ; Length: bytes (0-4).
    INC HL
    LD A, (HL)                                  ; Offset of the length in the fixed bytes.
    LD (tzxLenOffset), A
    INC HL
    LD A, (HL)                                  ; Length factor (1, 2, 3).
    LD (tzxFactor), A
    PUSH BC                                     ; Read the fixed bytes.
    LD B, 0
    LD DE, tzxFixed
    CALL ReadTo
    POP BC
    RET C
    LD HL, tzxFixed                             ; CDE = length.
    LD A, (tzxLenOffset)
    ADD HL, A
    LD C, 0
    LD DE, 0
    LD A, B
    OR A
    JR Z, .length
    LD E, (HL)
    INC HL
    DEC A
    JR Z, .length
    LD D, (HL)
    INC HL
    DEC A
    JR Z, .length
    LD C, (HL)
    INC HL
    DEC A
    JR Z, .length
    LD A, (HL)                                  ; 4-byte length: more than 16M, damaged.
    OR A
    SCF
    RET NZ
.length
    LD A, (tzxFactor)                           ; Length * factor (2 or 3: small counts).
    CP 1
    JR Z, .lengthDone
    LD H, D
    LD L, E
    ADD HL, DE
    CP 3
    JR NZ, .times2
    ADD HL, DE
.times2
    EX DE, HL
    LD C, 0
.lengthDone
    LD A, (tzxKind)
    OR A
    JR Z, .skipData
    CALL TapeBlock
    RET C
    JP .block
.skipData
    CALL Skip
    RET C
    JP .block

LoadSna:
    LD C, 0
    LD DE, 27
    CALL Skip
    RET C
    LD HL, $4000
    LD BC, $4000
    JP LoadBytes

LoadZ80:
    LD DE, tapeHeader                           ; 30 bytes.
    LD BC, 30
    CALL ReadTo
    RET C
    LD HL, (tapeHeader + 6)                     ; PC = 0: version 2 or 3.
    LD A, H
    OR L
    JR Z, .pages
    LD A, (tapeHeader + 12)                     ; Version 1: bit 5 = compressed.
    INC A
    JR NZ, .flags
    LD A, 2                                     ; 255 means 1.
.flags
    DEC A
    LD HL, $4000
    BIT 5, A
    JR NZ, .compressed
    LD BC, $4000
    JP LoadBytes
.compressed
    LD DE, $FFFF                                ; No length: up to the end marker.
    LD A, 1
    LD (z80EndMarker), A
    JP Unrle
.pages
    XOR A
    LD (z80EndMarker), A
    CALL GetByte                                ; Length of the extra header.
    RET C
    LD E, A
    CALL GetByte
    RET C
    LD D, A
    LD C, 0
    CALL Skip
    RET C
.page
    CALL GetByte                                ; Length, page.
    CCF
    RET NC                                      ; End of the file: done.
    LD E, A
    CALL GetByte
    RET C
    LD D, A
    CALL GetByte
    RET C
    CP 8                                        ; Page 8: $4000-$7FFF.
    JR NZ, .skipPage
    LD HL, $4000
    LD A, D
    AND E
    INC A
    JR NZ, .compressedPage
    LD BC, $4000                                ; $FFFF: not compressed.
    CALL LoadBytes
    RET C
    JR .page
.compressedPage
    CALL Unrle
    RET C
    JR .page
.skipPage
    LD A, D
    AND E
    INC A
    JR NZ, .skip
    LD DE, $4000
.skip
    LD C, 0
    CALL Skip
    RET C
    JR .page

; Decompresses DE bytes of the file to address HL: ED ED n v = n times v. With z80EndMarker,
; until 00 ED ED 00 or the end of the file.
Unrle:
    LD A, D
    OR E
    RET Z
    CALL .get
    RET C
    CP $ED
    JR Z, .ed
    LD B, A
    OR A
    JR NZ, .plain
    LD A, (z80EndMarker)                        ; 00: the end marker?
    OR A
    JR Z, .plainZero
    LD A, D
    OR E
    JR Z, .plainZero
    CALL .get
    RET C
    CP $ED
    JR Z, .zeroEd
    CALL PutBack
    INC DE
.plainZero
    XOR A
    CALL Store
    JR Unrle
.zeroEd
    CALL .get                                   ; 00 ED: the marker is 00 ED ED 00.
    RET C
    CP $ED
    JR NZ, .zeroEdOther
    CALL .get
    RET C
    OR A
    RET Z                                       ; End marker.
    LD B, A                                     ; 00 then ED ED n v: n = B.
    XOR A
    CALL Store
    JR .run
.zeroEdOther
    CALL PutBack                                ; 00, ED, x.
    INC DE
    XOR A
    CALL Store
    LD A, $ED
    CALL Store
    JR Unrle
.plain
    LD A, B
    CALL Store
    JR Unrle
.ed
    LD A, D
    OR E
    JR Z, .plainEd
    CALL .get
    RET C
    CP $ED
    JR Z, .rle
    CALL PutBack
    INC DE
.plainEd
    LD A, $ED
    CALL Store
    JR Unrle
.rle
    CALL .get                                   ; n.
    RET C
    LD B, A
.run
    CALL .get                                   ; v.
    RET C
    LD C, A
    LD A, B
    OR A
    JR Z, Unrle
.repeat
    LD A, C
    CALL Store
    DJNZ .repeat
    JP Unrle
.get                                            ; GetByte, DE - 1.
    CALL GetByte
    RET C
    DEC DE
    OR A
    RET

;----------------------------------------------------------;
;                          Data                            ;
;----------------------------------------------------------;
loaders:        DW LoadTzx, LoadTap, LoadZ80, LoadSna
extensions:     DB "TZX", 0, "TAP", 0, "Z80", 0, "SNA", 0, 0
tzxSignature:   DB "ZXTape!", $1A
; TZX blocks: ID, kind (1 = tape data), fixed bytes, length bytes, length offset, factor.
tzxBlocks:
    DB $10, 1, 4, 2, 2, 1                       ; Standard speed data.
    DB $11, 1, 18, 3, 15, 1                     ; Turbo speed data.
    DB $14, 1, 10, 3, 7, 1                      ; Pure data.
    DB $12, 0, 4, 0, 0, 1                       ; Pure tone.
    DB $13, 0, 1, 1, 0, 2                       ; Pulses: 2 bytes each.
    DB $15, 0, 8, 3, 5, 1                       ; Direct recording.
    DB $18, 0, 4, 3, 0, 1                       ; CSW recording (4-byte length).
    DB $19, 0, 4, 3, 0, 1                       ; Generalized data.
    DB $20, 0, 2, 0, 0, 1                       ; Pause.
    DB $21, 0, 1, 1, 0, 1                       ; Group start.
    DB $22, 0, 0, 0, 0, 1                       ; Group end.
    DB $23, 0, 2, 0, 0, 1                       ; Jump.
    DB $24, 0, 2, 0, 0, 1                       ; Loop start.
    DB $25, 0, 0, 0, 0, 1                       ; Loop end.
    DB $26, 0, 2, 2, 0, 2                       ; Call sequence.
    DB $27, 0, 0, 0, 0, 1                       ; Return.
    DB $28, 0, 2, 2, 0, 1                       ; Select block.
    DB $2A, 0, 4, 0, 0, 1                       ; Stop if 48K.
    DB $2B, 0, 5, 0, 0, 1                       ; Signal level.
    DB $30, 0, 1, 1, 0, 1                       ; Text.
    DB $31, 0, 2, 1, 1, 1                       ; Message.
    DB $32, 0, 2, 2, 0, 1                       ; Archive info.
    DB $33, 0, 1, 1, 0, 3                       ; Hardware type: 3 bytes each.
    DB $35, 0, 20, 3, 16, 1                     ; Custom info (4-byte length).
    DB $5A, 0, 9, 0, 0, 1                       ; Glue.
    DB $FF

txtFolder:      DB ".", 0
txtOutput:      DB "Jetpac.nex", 0
txtTitle:       DB "JETPAC FOR THE ZX SPECTRUM NEXT", 0
txtSelect:      DB "Select your original Jetpac:", 0
txtKeys:        DB "Q/A or cursor keys, ENTER", 0
txtInfo:        DB "Jetpac file missing? Copy it to", 0 ; 4 rows, 32 columns at most.
                DB "this folder: .tzx .tap .z80 .sna", 0
                DB "Info & cheats: github.com/", 0
                DB "maciejmiklas/jetpac-next-patch", 0
txtNoFiles:     DB "No files in this folder.", 0
txtReading:     DB "Reading...", 0
txtNotGame:     DB "Cannot patch this file:", 0
txtFormats:     DB "not a .tzx .tap .z80 .sna file.", 0
txtOtherEdition: DB "not the supported Jetpac.", 0
txtCannotRead:  DB "Cannot read this file.", 0
txtDamaged:     DB "It seems to be damaged.", 0
txtCannotWrite: DB "Cannot write Jetpac.nex.", 0
txtDone:        DB "Patch successful!", 0
txtDone2:       DB "Restart Next and enjoy the game!", 0

    INCLUDE "splash.asm"
    INCLUDE "patch_info.asm"                    ; CRC, copy runs (tools/make_patch.py).

nexHeader:
    INCBIN "../data/template.nex", 0, NEX_HEADER_SIZE

IN_BUFFER_SIZE  = 512
fileCount:      DB 0
listRow:        DB 0
listFile:       DB 0
statusText:     DW 0
statusText2:    DW 0
statusAttr:     DB 0
selected:       DB 0
listFirst:      DB 0
printAttr:      DB 0
dirHandle:      DB 0
fileHandle:     DB 0
fileNamePtr:    DW 0
loader:         DB 0
codeShift:      DB 0
crcShift:       DB 0
crc:            DW 0
inLeft:         DW 0
inPtr:          DW 0
inEof:          DB 0
pushed:         DB 0
pushedByte:     DB 0
screenLoaded:   DB 0
tapeCode:       DB 0
tapeHeader:     DS 30
tzxKind:        DB 0
tzxLenOffset:   DB 0
tzxFactor:      DB 0
tzxFixed:       DS 20
z80EndMarker:   DB 0
dirEntry:       DS 1 + 256 + 8
inBuffer:       DS IN_BUFFER_SIZE
CodeEnd:
    ASSERT CodeEnd <= WINDOW5

;----------------------------------------------------------;
;                 Template banks 20, 21, 22                ;
;----------------------------------------------------------;
    MMU 6 7, TEMPLATE_BANK * 2
    ORG $C000
    INCBIN "../data/template.nex", NEX_HEADER_SIZE, $4000
    MMU 6 7, (TEMPLATE_BANK + 1) * 2
    ORG $C000
    INCBIN "../data/template.nex", NEX_HEADER_SIZE + $4000, $4000
    MMU 6 7, (TEMPLATE_BANK + 2) * 2
    ORG $C000
    INCBIN "../data/template.nex", NEX_HEADER_SIZE + $8000, $4000

    SAVENEX OPEN "JetpacPatch.nex", Start, stackTop
    SAVENEX CORE 3, 0, 0
    SAVENEX CFG 0
    SAVENEX AUTO
    SAVENEX CLOSE
