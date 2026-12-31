; FAT95 file system handler for AmigaOS
; Copyright (C) 2013  Torsten Jager <t.jager@gmx.de>
; This file is part of FAT95, a free FAT compatible file system for Amiga.
;
; This handler is free software; you can redistribute it and/or
; modify it under the terms of the GNU Lesser General Public
; License as published by the Free Software Foundation; either
; version 2.1 of the License, or (at your option) any later version.
;
; This handler is distributed in the hope that it will be useful,
; but WITHOUT ANY WARRANTY; without even the implied warranty of
; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU
; Lesser General Public License for more details.
;
; You should have received a copy of the GNU Lesser General Public
; License along with this library; if not, write to the Free Software
; Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA

; --- Includes ---
	include	"fat95_version.i"

;--- from exec.library -------------------------------------

CALLEXEC macro
	move.l	ExecBase(a4),a6
	jsr	\1(a6)
	endm

CALLSAME macro
	jsr	\1(a6)			;same library as last CALLxxx
	endm

; --- 32-bit math: inline on 68020+, bsr to helper on 68000 ---
; The helper bodies (UMul32 / UDivMod32 / Log2) are compiled out of
; the 020+ binary via `ifnd __68020__` below.

UMUL32	macro				;d0 = d0 * d1 (u32)
	ifd	__68020__
	mulu.l	d1,d0
	else
	bsr	UMul32
	endif
	endm

UDIVMOD32 macro				;d0 = d0/d1, d1 = d0 mod d1 (u32)
	ifd	__68020__
	divul.l	d1,d1:d0
	else
	bsr	UDivMod32
	endif
	endm

LOG2	macro				;d0 = log2(d0), d0 != 0
	ifd	__68020__
	bfffo	d0{0:32},d0
	eori.w	#31,d0
	else
	bsr	Log2
	endif
	endm

EXTBL	macro				;sign-extend byte \1 to longword
	ifd	__68020__
	extb.l	\1
	else
	ext.w	\1
	ext.l	\1
	endif
	endm

; --- 68000-only clr.l <mem> avoidance --------------------------
; On 68000/010 clr.l <ea> does a useless dummy read of the
; destination before writing zero. 68020+ skips that read, so
; clr.l is the right choice there. Use ZCLRL via a pre-zeroed
; data register so the 68000 build emits move.l Dn,<ea> while
; the 020+ build keeps native clr.l (and the binary stays
; bit-identical on that tier).

ZCLRL_INIT macro			;zero scratch reg \1 (no-op on 020+)
	ifnd	__68020__
	moveq.l	#0,\1
	endif
	endm

ZCLRL	macro				;clear long at \1; \2 = zero reg (ignored on 020+)
	ifd	__68020__
	clr.l	\1
	else
	move.l	\2,\1
	endif
	endm

ZCLRW	macro				;clear word at \1; \2 = zero reg (ignored on 020+)
	ifd	__68020__
	clr.w	\1
	else
	move.w	\2,\1
	endif
	endm

ZCLRB	macro				;clear byte at \1; \2 = zero reg (ignored on 020+)
	ifd	__68020__
	clr.b	\1
	else
	move.b	\2,\1
	endif
	endm

; --- 68080 quad clear ------------------------------------------
; clr.q zeroes 8 bytes per instruction.

CLRQ	macro				;clear 8 bytes at \1; \2 = zero reg, 020/000 only
	ifd	APOLLOON
	machine	68080
	clr.q	\1
	machine	68020
	else
	ifd	__68020__
	clr.l	\1
	clr.l	\1
	else
	move.l	\2,\1
	move.l	\2,\1
	endif
	endif
	endm

RSALIGN	macro				;round the rs counter up to a multiple of \1
	rsset	(__RS+\1-1)&-\1
	endm

; --- ROM-resident InitCode tunables ----------------------------
; When fat95 is baked into a Kickstart ROM, InitCode registers one
; FileSysEntry per FAT\<n> partition selector in FileSystem.resource so
; MountList entries with any of those DOS types match the ROM handler.
; 0 = whole disk/floppy, 1..12 = partition.resource index 0..11 (MBR
; primaries 0-3, logicals 4..).
FAT_MAX_REG_VARIANT	equ	12

; Device-name-suffix scheme. One DosType for every FAT mount; the
; partition selector comes from the trailing decimal digits of the
; device name (CF0:, CF1:, ...) instead of the DosType low byte. $FF
; (255) is reserved as the marker because no real MBR/RDB/GPT layout
; reaches partition 255, so it never collides with a FAT\<n>
; DosType-byte selector. See SetPartSelector.
DEVICE_DOSTYPE_MARKER	equ	("FAT"<<8)+$ff	;= $464154FF

_AbsExecBase	= 4

Forbid		= -132
Permit		= -138
AllocMem	= -198
FreeMem		= -210
AddHead		= -240
Remove		= -252
FindTask	= -294
Wait		= -318
Signal		= -324
AllocSignal	= -330
FreeSignal	= -336
PutMsg		= -366
GetMsg		= -372
ReplyMsg	= -378
WaitPort	= -384
CloseLibrary	= -414
OpenDevice	= -444
CloseDevice	= -450
DoIO		= -456
SendIO		= -462
CheckIO		= -468
WaitIO		= -474
AbortIO		= -480
OpenResource	= -498
TypeOfMem	= -534
OpenLibrary	= -552
FindResident	= -96
InitResident	= -102
CopyMem		= -624

;struct Node
LN_Succ		=  0
LN_Pred		=  4
LN_Type		=  8
LN_Pri		=  9
LN_Name		= 10
LN_Sizeof	= 14

;LN_Type
NT_PROCESS	= 13

;struct MsgPort
MP_Flags	= 14
MP_SigBit	= 15
MP_SigTask	= 16
MP_MsgList	= 20
MP_Sizeof	= 34

;struct Message
MN_ReplyPort	= 14
MN_Length	= 18

;struct Interrupt
IS_Data		= 14
IS_Code		= 18
IS_Sizeof	= 22

;memory type
MEMF_NORM	= 0
MEMF_PUBLIC	= 1
MEMF_CLEAR	= $10000

;struct Library
LIB_Version	= 20

;device vectors
BeginIO		= -30

;struct Resident
RT_MatchWord	= 0
RT_MatchTag	= 2
RT_EndSkip	= 6
RT_Flags	= 10
RT_Version	= 11
RT_Type		= 12
RT_Priority	= 13
RT_Name		= 14
RT_IDString	= 18
RT_Init		= 22
RT_Sizeof	= 26

RTC_MATCHWORD	= $4afc

;--- from utility.library ----------------------------------

;struct Hook
H_MinNode	= 0
H_Entry		= 8
H_SubEntry	= 12
H_Data		= 16
H_Sizeof	= 20

;Tags
TAG_DONE	= 0

;--- from graphics.library ---------------------------------

CALLGRAF macro
	move.l	GrafBase(a4),a6
	jsr	\1(a6)
	endm

Text		= -60
SetFont		= -66
Move		= -240
RectFill	= -306
SetAPen		= -342
GetScreenDrawInfo = -690
FreeScreenDrawInfo = -696

;struct RastPort
RP_APen		= 25
RP_BPen		= 26
RP_Font		= 52
RP_TxHeight	= 58
RP_TxBaseline	= 62

;struct DrawInfo
DRI_NumPens	= 2
DRI_Pens	= 4

;DRI_Pens
TEXTPEN		= 4
SHINEPEN	= 6
SHADOWPEN	= 8
FILLPEN		= 10
FILLTEXTPEN	= 12
BACKGROUNDPEN	= 14

;--- from intuition.library --------------------------------

CALLINT	macro
	move.l	IntBase(a4),a6
	jsr	\1(a6)
	endm

CloseWindow	= -72
LockPubScreen	= -510
UnlockPubScreen	= -516
OpenWindowTagList = -606

;OpenWindow Tags
WA_Left		= $80000064
WA_Top		= $80000065
WA_Width	= $80000066
WA_Height	= $80000067
WA_IDCMP	= $8000006a
WA_Flags	= $8000006b
WA_Title	= $8000006e
WA_CustomScreen	= $80000070
WA_Activate	= $80000089

;struct screen
SCR_Width	= 12
SCR_Height	= 14
SCR_BarHeight	= 30
SCR_WBorTop	= 35
SCR_WBorLeft	= 36
SCR_WBorRight	= 37
SCR_WBorBottom	= 38
SCR_RastPort	= 84

;struct Window
WIN_Width	= 8
WIN_Height	= 10
WIN_Flags	= 24
WIN_Screen	= 46
WIN_RastPort	= 50
WIN_BorderLeft	= 54
WIN_BorderTop	= 55
WIN_BorderRight	= 56
WIN_IDCMPFlags	= 82
WIN_UserPort	= 86

;WIN_Flags
WFLG_DRAGBAR	   = 2
WFLG_DEPTHGADGET   = 4
WFLG_CLOSEGADGET   = 8
WFLG_SMART_REFRESH = 0
WFLG_ACTIVATE	   = $1000

;WIN_IDCMPFlags
IDCMP_GADGETDOWN  = $20
IDCMP_GADGETUP	  = $40
IDCMP_CLOSEWINDOW = $200
IDCMP_RAWKEY	  = $400
IDCMP_VANILLAKEY  = $200000

;struct IntuiMessage
IM_Message	= 0
IM_Class	= 20
IM_Code		= 24
IM_Qualifier	= 26
IM_IAddress	= 28
IM_MouseX	= 32
IM_MouseY	= 34
IM_Seconds	= 36
IM_Micros	= 40
IM_IDCMPWindow	= 44
IM_Sizeof	= 48

;struct IntuiText
IT_X		= 4
IT_Y		= 6
IT_TextFont	= 8
IT_String	= 12
IT_Next		= 16
IT_Sizeof	= 20

CR		= 13
LF		= 10

KEY_ESC		= 27

;--- from dos.library --------------------------------------

CALLDOS	macro
	move.l	DosBase(a4),a6
	jsr	\1(a6)
	endm

UnloadSeg	= -156
DateStamp	= -192
MatchPatternNoCase = -972

;struct DosPacket
DP_Message	=  0
DP_MsgPort	=  4
DP_Type		=  8
DP_Res1		= 12
DP_Res2		= 16
DP_Arg1		= 20
DP_Arg2		= 24
DP_Arg3		= 28
DP_Arg4		= 32
DP_Arg5		= 36
DP_Sizeof	= 48

;struct FileSysStartupMsg
FSSM_Unit	= 0
FSSM_Device	= 4
FSSM_Environ	= 8
FSSM_Flags	= 12
FSSM_Sizeof	= 16

;struct DosEnvec
DE_TableSize	= 0
DE_SizeBlock	= 4			;in longwords
DE_SecOrg	= 8
DE_Surfaces	= 12
DE_SectorPerBlock = 16
DE_BlocksPerTrack = 20
DE_Reserved	= 24
DE_PreAlloc	= 28
DE_Interleave	= 32
DE_LowCyl	= 36
DE_HighCyl	= 40
DE_NumBuffers	= 44
DE_BufMemType	= 48
DE_MaxTransfer	= 52
DE_Mask		= 56
DE_BootPri	= 60
DE_DosType	= 64
DE_Baud		= 68
DE_Control	= 72
DE_BootBlocks	= 76
DE_Sizeof	= 80

;struct FileLock
FL_Link		= 0
FL_Key		= 4
FL_Access	= 8
FL_Task		= 12
FL_Volume	= 16
FL_Sizeof	= 20

;FL_Access values
SHARED_LOCK	= -2
EXCLUSIVE_LOCK	= -1

;struct FileHandle
FH_Arg1		= 36

;DiskType
ID_NONE		= -1			;no disk inserted
ID_BUSY		= "BUSY"		;inhibited
ID_BAD		= "BAD"<<8		;unreadable
ID_NDOS		= "NDOS"		;readable but incomprehensible
ID_DOS		= "DOS"<<8		;valid

;DiskState
ID_WRITE_PROT	= 80			;read only
ID_VALIDATING	= 81
ID_VALIDATED	= 82

;struct DeviceNode = struct DosList
DOL_Handler	= 16
DOL_StackSize	= 20
DOL_Priority	= 24
DOL_Startup	= 28
DOL_SegList	= 32
DOL_GlobVec	= 36

;struct VolumeNode = struct DosList
DOL_Next	= 0
DOL_Type	= 4			; = DLT_VOLUME
DOL_Task	= 8
DOL_Lock	= 12
DOL_VolumeDate	= 16
DOL_LockList	= 28
DOL_DiskType	= 32
DOL_Unused	= 36
DOL_Name	= 40
DOL_Sizeof	= 44

;DOL_Type values
DLT_VOLUME	= 2

;DOS error codes for ErrorNum
;0	OK
;103	insufficient memory
;115	invalid count
;202	object still in use
;203	object already exists
;205	no such channel
;209	unknown DosPacket command
;212	directory instead of file or vice versa
;213	disk not validated
;214	disk read only
;216	directory not empty
;218	this disk not mounted
;219	invalid file seek position
;221	disk full
;222	file protected from deletion
;223	file write protected
;225	disk malformatted
;226	no disk
;232	no further directory entries
;236	not implemented

;struct DateStamp
DS_Days		=  0
DS_Mins		=  4
DS_Ticks	=  8
DS_Sizeof	= 12

;struct FileInfoBlock
FIB_DiskKey	 =   0
FIB_DirEntryType =   4
FIB_Name	 =   8
FIB_Position	 = 114			;internal use only, behind the longest name
FIB_Protection	 = 116
FIB_EntryType	 = 120
FIB_Size	 = 124
FIB_NumBlocks	 = 128
FIB_Date	 = 132
FIB_Comment	 = 144
FIB_OwnerUID	 = 224
FIB_OwnerGID	 = 226
FIB_Size64	 = 228
FIB_NumBlocks64	 = 236
FIB_Sizeof	 = 260

;struct ExAllControl
EAC_Entries	= 0
EAC_LastKey	= 4
EAC_MatchString	= 8
EAC_MatchFunc	= 12
EAC_Sizeof	= 16

;struct ExAllData
ED_Next		= 0
ED_Name		= 4
ED_Type		= 8
ED_Size		= 12
ED_Prot		= 16
ED_Days		= 20
ED_Mins		= 24
ED_Ticks	= 28
ED_Comment	= 32
ED_OwnerUID	= 36
ED_OwnerGID	= 38
ED_Sizeof	= 40

;struct InfoData
ID_NumSoftErrors =  0
ID_UnitNumber	 =  4
ID_DiskState	 =  8
ID_NumBlocks	 = 12
ID_BlocksUsed	 = 16
ID_BytesPerBlock = 20
ID_DiskType	 = 24
ID_VolumeNode	 = 28
ID_InUse	 = 32
ID_Sizeof	 = 36

TRUE		= -1
FALSE		= 0

;--- from filesystem.resource ------------------------------

;struct FileSystemResource
FSR_IdString	= 14
FSR_List	= 18
FSR_Sizeof	= 30

;struct FileSystemEntry
FSE_DosType	= 14
FSE_Version	= 18
FSE_Revision	= 20
FSE_PatchFlags	= 22
FSE_Type	= 26
FSE_Task	= 30
FSE_Lock	= 34
FSE_Handler	= 38
FSE_StackSize	= 42
FSE_Priority	= 46
FSE_Startup	= 50
FSE_SegList	= 54
FSE_GlobVec	= 58
FSE_MySizeof	= 62

;--- from trackdisk/mfm.device -----------------------------

;struct TrackdiskRequest
IO_Device	= 20
IO_Unit		= 24
IO_Command	= 28
IO_Flags	= 30
IO_Error	= 31
IO_Actual	= 32
IO_Length	= 36
IO_Data		= 40
IO_Offset	= 44
IO_SimpleSizeof	= 48

IO_ChangeNum	= 48
IO_SecLabel	= 52
IO_Sizeof	= 56

;IO_Flags
IOF_QUICK	= 1

;ln_Type
NT_MESSAGE	= 5
NT_FREEMSG	= 6

;struct DriveGeometry
DG_SectorSize	= 0
DG_TotalSectors	= 4
DG_Cylinders	= 8
DG_CylSectors	= 12
DG_Heads	= 16
DG_TrackSectors	= 20
DG_BufMemType	= 24
DG_DeviceType	= 28
DG_Flags	= 29
DG_Reserved	= 30
DG_Sizeof	= 32

;commands
CMD_READ	= 2
CMD_WRITE	= 3
CMD_UPDATE	= 4
CMD_CLEAR	= 5
TD_MOTOR	= 9
TD_CHANGENUM	= 13
TD_CHANGESTATE	= 14
TD_PROTSTATUS	= 15
TD_GETDRIVETYPE	= 18
TD_ADDCHANGEINT	= 20
TD_REMCHANGEINT	= 21
TD_GETGEOMETRY	= 22
ETD_READ	= $8002
ETD_WRITE	= $8003
ETD_UPDATE	= $8004

;NSD and TD64 commands
NSCMD_DEVICEQUERY  = $4000
NSCMD_TD_READ64	   = $c000
NSCMD_TD_WRITE64   = $c001

;struct NSDeviceQueryResult
QR_DevQueryFormat  = 0
QR_SizeAvailable   = 4
QR_DeviceType	   = 8
QR_DeviceSubType   = 10
QR_SupportedCmds   = 12
QR_Sizeof	   = 16

;QR_DeviceType
NSDEVTYPE_TRACKDISK = 5

;error codes
IOERR_OPENFAIL	   = -1
IOERR_ABORTED	   = -2
IOERR_NOCMD	   = -3
IOERR_BADLENGTH	   = -4
TDERR_NOTSPECIFIED = 20
TDERR_NOSECHDR	   = 21
TDERR_WRITEPROT	   = 28
TDERR_DISKCHANGED  = 29
TDERR_NOMEM	   = 31
TDERR_BADUNITNUM   = 32
TDERR_DRIVEINUSE   = 34

;--- from scsi.device --------------------------------------

;struct SCSICmd
SCSI_Data	 = 0
SCSI_Length	 = 4
SCSI_Actual	 = 8
SCSI_Command	 = 12
SCSI_CmdLength	 = 16
SCSI_CmdActual	 = 18
SCSI_Flags	 = 20
SCSI_Status	 = 21
SCSI_SenseData	 = 22
SCSI_SenseLength = 26
SCSI_SenseActual = 28
SCSI_Sizeof	 = 30

;SCSI_Flags
SCSIF_WRITE	= 0
SCSIF_READ	= 1
SCSIF_AUTOSENSE	= 2

;commands
HD_SCSICMD	= 28

;SCSI commands
TESTUNITREADY	= $00
REQUESTSENSE	= $03
READCAPACITY	= $25
READ10		= $28
WRITE10		= $2a

;--- from timer.device -------------------------------------

;library functions
GetSysTime	= -66

;struct TimeRequest
TR_Seconds	= 32
TR_Micros	= 36
TR_Sizeof	= 40

;commands
TR_ADDREQUEST	= 9
TR_GETSYSTIME	= 10

;units
UNIT_VBLANK	= 1

;--- from input.device -------------------------------------

;struct InputEvent
IE_NextEvent	= 0
IE_Class	= 4
IE_SubClass	= 5
IE_Code		= 6
IE_Qualifier	= 8
IE_Addr		= 10
IE_TimeStamp	= 14
IE_Sizeof	= 22

;IE_Class
IECLASS_DISKREMOVED	= 15
IECLASS_DISKINSERTED	= 16

;IE_Qualifier
IEQUAL_MULTIBROADCAST	= $800

;commands
IND_WRITEEVENT	= 11

;--- private data struktures & definitions -----------------

;determine FAT Type
MINCLUSTERS16	= $ff7-2		;$ff7 = "bad FAT12 cluster"
MINCLUSTERS32	= $fff7-2		;$fff7 = "bad FAT16 cluster"

;struct FAT32Buffer
	rsreset
F32B_Node		rs.b	8
F32B_Start		rs.l	1
F32B_Flags		rs.l	1
F32B_Data		rs.b	$4000
F32B_Sizeof		rs.b	0

;struct ExtDosList
	rsset	DOL_Sizeof
XDOL_XLockList		rs.b	12
XDOL_Name		rs.b	16
XDOL_Sizeof		rs.b	0

;struct DiskKey
	rsreset
DKEY_BlockNum		rs.l	1
DKEY_Offset		rs.w	1
DKEY_Sizeof		rs.b	0

;struct MSDirEntry		MS-DOS directory entry
MSDE_Name	= 0		;8 chars, space padded
MSDE_Ext	= 8		;dto., 3 chars name extension
MSDE_Flags	= 11
MSDE_unused1	= 12
MSDE_CheckSum	= 13		;only in extended entries
MSDE_CMilSecs	= 13		;only in standard entries, ms/10
MSDE_CTime	= 14		;creation time
MSDE_CDate	= 16
MSDE_ADate	= 18		;last access date
MSDE_1H		= 20		;FAT32: high word for MSDE_1L
MSDE_Time	= 22		;hour<<11 + minute<<5 + second/2
MSDE_Date	= 24		;(year-1980)<<9 + month<<5 + day
MSDE_1L		= 26		;# 1. cluster of file or directory table
MSDE_FSize	= 28		;file size in bytes (unsigned)
MSDE_Sizeof	= 32

MAXNAMELEN	= 104		;per file or directory

;struct ExtMSDirEntry
	rsset	MSDE_Sizeof
XMSDE_Key		rs.l	1		;location of standard entry
XMSDE_Offset		rs.w	1
XMSDE_ExtKey		rs.l	1		;location of first extended entry or 0
XMSDE_ExtOffset		rs.w	1
XMSDE_unused		rs.w	1
XMSDE_ExtNum		rs.b	1		;count of extended entries
XMSDE_FNCheck		rs.b	1		;checksum for extended entries
XMSDE_SizeHi	= XMSDE_unused	;exFAT: high longword of the file size,
						;replaces unused, ExtNum and FNCheck
XMSDE_FNLength		rs.b	1		;long name as both BStr and CStr
XMSDE_FullName		rs.b	8*13+3		;room for 8 extensions
XMSDE_VDL		rs.l	1		;exFAT: valid data length, low longword..
XMSDE_VDLHi		rs.l	1		;..and high longword
XMSDE_MMilSecs		rs.b	1		;exFAT: change time, 10 ms units 0 to 199
XMSDE_Meta		rs.b	1		;exFAT: bit 7 = fat95's own entries present,
	RSALIGN	4
						;bits 0-6 = comment length
XMSDE_Prot		rs.l	1		;exFAT: protection bits of the own entry
XMSDE_Owner		rs.l	1		;exFAT: UID << 16 + GID
XMSDE_Sizeof		rs.b	0

;MSDE_Name[0] special values
MSDEB_UNUSED	= 0		;never used before (no need to scan further)
MSDEB_DELETED	= $e5		;deleted

;MSDE_Flags
;0 = protected from writing and deleting
;1 = hidden (1 & 2 maybe swapped)
;2 = system
;3 = volume name and date
;4 = subdirectory
;5 = not archived

;struct XLock
	rsreset
XL_Node			rs.b	8		;struct MinNode
XL_OpenCnt		rs.w	1		;<0 when opened exclusively
XL_Flags		rs.w	1		;see below
XL_Parent		rs.l	1		;struct XLock *parent
XL_Volume		rs.l	1		;struct DosList *Volume
XL_FilePos		rs.l	1		;highest seen byte offs..
XL_FileChain		rs.l	1		;..and cluster
XL_MSDE			rs.b	XMSDE_Sizeof	;struct ExtMSDirEntry
XL_Key		= XL_MSDE+XMSDE_Key
XL_Offset	= XL_MSDE+XMSDE_Offset
XL_FilePosHi		rs.l	1		;high longword of XL_FilePos
XL_Sizeof		rs.b	0

;XL_Flags
;bit #	15	= "there are open and changed files in this directory"

;special LocateObj() modes (yyy_MODE & xxx_LOCK)
CREATE_MODE	= $7fffffff	;create if nonexistant
FORCE_MODE	= $3fffffff	;create always
INTERNAL_MODE	= $dfffffff	;allow multiple opens of exclusive locks

;struct FileHandleExtension	;pointer to that in FH_Arg1
	rsreset
XFH_Node		rs.b	8
XFH_XLock		rs.l	1
XFH_CurrentPos		rs.l	1
XFH_Cluster		rs.l	1
; Current cluster: 0 for an empty file, >0 for data, <0 at chain end/error.
XFH_Changed		rs.w	1		;0 or 1
			rs.w	1		;unused
XFH_PosHi		rs.l	1		;high longword of XFH_CurrentPos
XFH_Sizeof		rs.b	0

;struct RecordLock		;a record lock, or a packet that waits for one
	rsreset
RL_Timer		rs.b	TR_Sizeof	;timeout of a waiting one, must be first
RL_Next			rs.l	1
RL_File			rs.l	1		;&FileHandleExtension
RL_Offset		rs.l	1
RL_Length		rs.l	1
RL_Packet		rs.l	1		;the waiting packet, 0 when locked
RL_Shared		rs.w	1		;0 = exclusive
RL_Sizeof		rs.b	0

;LockRecord() modes
REC_EXCLUSIVE		= 0
REC_EXCLUSIVE_IMMED	= 1
REC_SHARED		= 2
REC_SHARED_IMMED	= 3

;struct BlockBuffer
	rsreset
BB_Node			rs.b	8		;struct MinNode for chaining in BlockList
BB_BlockNum		rs.l	1		;0 = start of volume
BB_Blocks		rs.l	1
			rs.l	1		;unused
BB_OpenCnt		rs.w	1		;access count; Bit 15 = "changed"
BB_Flags		rs.w	1		;Bit 1 = "directory buffer"
						;Bit 2 = "root directory"
						;Bit 3 = "single block"
BB_DirtyFlags		rs.b	16
BB_Data			rs.b	0		;block contents here

;NewFlags - deferred operations:
;Bit	0 = turn off motor (floppy/ZIP drives only)
;	1 = do ETD_UPDATE
;	2 = write user data
;	3 = write FAT

;*** Global vars *******************************************

	include	"fat95_vars.i"

OEM_INV		= 128		;bytes of the inverse OEM map
OEM_FWD		= 96		;bytes of the forward OEM map
WANTED_MAX	= 104		;units of a name component at most

;*** Here we go!! ******************************************

S_GLOBALS	= -4

Start:
	bra.s	s_start
s_resident:
	dc.w	RTC_MATCHWORD
	dc.l	s_resident
	dc.l	CodeEnd
	; RT_FLAGS=RTF_COLDSTART so exec's InitResidentLists invokes
	; InitCode when fat95 is baked into a Kickstart ROM.
	dc.b	1, FILE_VERSION, 0, 0
	dc.l	NodeName
	dc.l	IDStr+6			;skip "$VER: " prefix so RT_IdString
	dc.l	InitCode
	dc.l	UIModule-Start		;extra info for Install95
s_start:
	ifd	APOLLOON
	ori.w	#$800,sr		;apollo bit: enables the LineA opcodes
	endif				;(user-mode write, 68080 only)
	link.w	a5,#S_GLOBALS
	movem.l	d2/a2-a4,-(sp)

	moveq.l	#(VarsSizeof+15)>>4,d2
	lsl.l	#4,d2
	move.l	d2,d0
	move.l	#MEMF_PUBLIC+MEMF_CLEAR,d1
	move.l	(_AbsExecBase).w,a6
	jsr	AllocMem(a6)
	move.l	d0,a4			;do not change this anymore!!!
	move.l	d0,S_GLOBALS(a5)
	beq.w	s_end			;no space for global vars

	move.l	d2,(a4)			;DebugSize
	move.w	#FILE_VERSION<<8+FILE_REVISION,DebugVersion(a4)
	move.b	#'^',EscChar(a4)	;Control n can change it
	move.l	(_AbsExecBase).w,ExecBase(a4)
	lea	IDStr+6(pc),a1		;skip "$VER: " prefix for clean LN_Name
	move.l	a1,ChangeInt+LN_Name(a4)
	move.l	a4,ChangeInt+IS_Data(a4)
	lea	IntCode(pc),a0
	move.l	a0,ChangeInt+IS_Code(a4) ;InterruptServer init
	lea	FileList(a4),a0
	bsr	InitList

	lea	Start(pc),a2		;UIModule is out of pc-relative reach
	add.l	#UIModule-Start,a2	;&configuration list
s_uiscan:
	move.l	(a2)+,d0		;data type
	beq.s	s_uidone

	move.l	(a2)+,d1		;data size
	move.l	a2,a0			;&data
	add.l	d1,a2
	cmp.l	#"unic",d0
	beq.s	s_uiunicode

	cmp.l	#"oem ",d0
	beq.s	s_uioem

	cmp.l	#"loca",d0
	bne.s	s_uiscan		;skip unknown chunk
s_uilocale:
	lea	UIText(a4),a1
s_uit1:
	moveq.l	#0,d0
	move.b	(a0)+,d0
	beq.s	s_uiscan

	cmp.w	#NUMUITEXTS+1,d0
	bcc.s	s_uit2

	subq.l	#1,d0
	lsl.l	#2,d0
	move.l	a0,(a1,d0.l)		;connect user texts
s_uit2:
	tst.b	(a0)+
	bne.s	s_uit2
	bra.s	s_uit1
s_uiunicode:
	move.l	a0,CodePage(a4)		;activate char map
	bra.s	s_uiscan
s_uioem:
	move.l	a0,OemPage(a4)
	bra.s	s_uiscan
s_uidone:
	bsr	InvertCodePage

	lea	DefaultEnvec(pc),a0	;load defaults
	lea	EnvecBuf(a4),a1
	moveq.l	#19,d1
	move.l	d1,(a1)+		;DE_TableSize
s_envfill:
	ifd	APOLLOON
	machine	68080
	movs.b	(a0)+,d0		;080: load and sign-extend in one
	machine	68020
	else
	move.b	(a0)+,d0
	EXTBL	d0
	endif
	move.l	d0,(a1)+
	subq.w	#1,d1
	bgt.s	s_envfill

	move.w	#128,EnvecBuf+DE_SizeBlock+2(a4)
	move.l	#"FAT"<<8,EnvecBuf+DE_DosType(a4)
	lea	MfmDevName(pc),a0
	move.l	a0,DevName(a4)

	moveq.l	#0,d0
	lea	DosName(pc),a1
	CALLEXEC OpenLibrary
	move.l	d0,DosBase(a4)
	sub.l	a1,a1
	CALLEXEC FindTask
	moveq.l	#$5c,d2
	add.l	d0,d2
	move.l	d2,pr_MsgPort(a4)

	move.l	d2,a0
	CALLEXEC WaitPort
	move.l	d2,a0
	CALLEXEC GetMsg
	move.l	d0,a0			;&StartupMsg
	move.l	LN_Name(a0),a2		;&DosPacket
	move.l	DP_Arg3(a2),d0
	lsl.l	#2,d0
	move.l	d0,DeviceNode(a4)

	move.l	d0,a0
	move.l	DOL_Startup(a0),d0
	beq.s	s_2

	lsl.l	#2,d0
	move.l	d0,StartupMsg(a4)
	move.l	d0,a0			;&FileSysStartupMsg
	move.l	(a0),UnitNumber(a4)
	move.l	FSSM_Flags(a0),DeviceFlags(a4)
	move.l	FSSM_Device(a0),d0
	beq.s	s_1

	lsl.l	#2,d0
	addq.l	#1,d0
	move.l	d0,DevName(a4)
s_1:
	move.l	FSSM_Environ(a0),d0
	beq.s	s_2

	lsl.l	#2,d0
	move.l	d0,a0			;&DosEnvec, contains MountList info
	lea	EnvecBuf(a4),a1
	bsr	CopyDosEnvec
s_2:
	tst.l	EnvecBuf+DE_LowCyl(a4)	;partition not at media start..
	sne	d0
	move.b	d0,SearchMode(a4)	;..= "auto mode OFF"
	bsr	SetPartSelector		;DosType byte or device-name suffix
	tst.l	d0
	bne.s	s_seldone		;bad device-name suffix -> fail mount
	bsr	OpenAll
s_seldone:
	move.l	d0,DP_Res2(a2)		;error code
	beq.s	s_openok

	clr.l	DP_Res1(a2)
	move.l	a2,a0
	bsr	ReplyDosPacket
	bra.w	s_exit

s_openok:
	move.l	DosType(a4),d0
	move.l	ExecBase(a4),a6
	bsr	RegisterFS		;allow sharing of code
	move.l	DeviceNode(a4),a0
	move.l	pr_MsgPort(a4),DOL_Task(a0)
	moveq.l	#-1,d0
	move.l	d0,DP_Res1(a2)
	move.l	a2,a0
	bsr	ReplyDosPacket		;return StartupMsg
	pea	ChangeInt(a4)
	bsr	DiskAddChInt		;enable disk change reports
	addq.l	#4,sp
	bsr	OpenDisk		;recognize disk
s_wait:
	move.l	SignalSet(a4),d0
	CALLEXEC Wait			;wait for order, disk change..
	tst.w	DiskChanged(a4)		;..or Timeout
	beq.s	s_getmsg

	bsr	IdentifyDisk
s_getmsg:
	move.l	S_GLOBALS(a5),a4	;safety
	ifd	RECORDLOCKING
	tst.l	RecordList(a4)
	beq.s	s_norec
	bsr	RecordTimeouts
s_norec:
	endif
	move.l	pr_MsgPort(a4),a0
	CALLEXEC GetMsg			;receive order
	tst.l	d0
	beq.w	s_nomsg			;no order

	move.l	d0,a0
	move.l	LN_Name(a0),a2		;&DosPacket
	move.l	a2,DosPacket(a4)	;for DoRequest()
	tst.w	DiskChanged(a4)
	beq.s	s_domsg

	bsr	IdentifyDisk
s_domsg:
	clr.l	DP_Res2(a2)		;default status
	clr.w	ErrorNum(a4)
	move.l	DP_Type(a2),d0		;command #
	subq.l	#5,d0
	bcs.s	s_unknown

	moveq.l	#35-5,d1
	cmp.l	d1,d0
	bcs.s	s_jump

	moveq.l	#82-5,d1
	cmp.l	d1,d0
	beq.w	Action82

	moveq.l	#87-5,d1
	cmp.l	d1,d0
	beq.w	Action87

	sub.l	#1004-35,d0
	bcs.s	s_unknown

	moveq.l	#35-5,d1
	cmp.l	d1,d0
	bcs.s	s_unknown

	moveq.l	#1037+35-1004-5,d1
	cmp.l	d1,d0
	bcs.s	s_jump

	sub.l	#4200-1037,d0
	bcs.s	s_unknown

	cmp.l	d1,d0
	bcs.s	s_unknown

	moveq.l	#4203+1037+35-4200-1004-5,d1
	cmp.l	d1,d0
	bcc	s_try64
s_jump:
	lea	s_tab(pc),a0
	add.l	d0,d0
	add.w	(a0,d0.l),a0
	jmp	(a0)
;--- actions that only report success ----------------------
; ACTION_IS_FILESYSTEM, ACTION_EXAMINE_ALL_END, ACTION_FREE_DISK_FSSM
s_true:
	moveq.l	#TRUE,d0
	bra.s	s_return

; the 64-bit packets lie above the table
s_try64:
	move.l	DP_Type(a2),d0
	cmp.l	#8001,d0
	blo	s_unknown
	cmp.l	#8004,d0
	bls	Action64
	cmp.l	#26408,d0
	blo	s_unknown
	cmp.l	#26410,d0
	bls	Action64E
s_unknown:
	ifd	RECORDLOCKING
	move.l	DP_Type(a2),d0
	sub.l	#2008,d0
	beq	Action2008
	subq.l	#1,d0
	beq	Action2009
	endif
	move.w	#209,ErrorNum(a4)	;"unsupported"
	moveq.l	#FALSE,d0
s_return:
	move.l	d0,DP_Res1(a2)		;...continue here
	move.w	ErrorNum(a4),d0
	beq.s	s_timer

	ext.l	d0
	move.l	d0,DP_Res2(a2)
	cmp.w	#232,d0
	beq.s	s_timer			;the end of a directory

	move.w	d0,LastDosError(a4)	;for debug95
s_timer:
	tst.w	NewFlags(a4)
	beq.s	s_reply

	bsr	DoTimer
s_reply:
	move.l	a2,a0
	bsr	ReplyDosPacket
	clr.l	DosPacket(a4)
	bra.w	s_getmsg

s_nomsg:
	move.l	BackgroundJob(a4),d1	;if no orders..
	beq.s	s_3

	move.l	d1,a1
	jsr	(a1)			;..do background jobs
	bra.w	s_getmsg
s_3:
	move.l	TimeRequest(a4),a1
	CALLEXEC CheckIO
	tst.l	d0
	beq.s	s_4			;no idle timeout yet

	tst.w	NewFlags(a4)
	beq.s	s_4			;no deferred work

	moveq.l	#0,d0
	bsr	UpdateDisk
	bra.w	s_getmsg
s_4:
	tst.w	PleaseUnmount(a4)
	beq.w	s_wait			;no unmount requested

	tst.w	PhysFlags(a4)
	beq.s	s_4a

;-- detach the volume before waiting for the last lock: Workbench
;   only drops the locks we are waiting for once the disk is gone
;   from the DOS list and DISKREMOVED has been reported
	bsr	CloseDisk		;unmount
	bsr	DoTimer
	bra.w	s_wait
s_4a:
	tst.l	NumLocks(a4)
	beq.s	s_5			;nothing left: settle, then exit

	bsr	DoTimer			;keep the settle window armed
	bra.w	s_wait			;still referenced, keep serving
s_5:
	move.l	TimeRequest(a4),a1
	CALLEXEC CheckIO
	tst.l	d0
	beq.w	s_wait			;no idle timeout

	bsr	_Forbid			;stop incoming orders
	moveq.l	#MP_MsgList,d0
	add.l	pr_MsgPort(a4),d0
	move.l	d0,a0
	addq.l	#4,d0
	cmp.l	(a0),d0
	beq.s	s_6

	bsr	_Permit			;we are not done...
	bra.w	s_getmsg
s_6:
	tst.w	PleaseUnmount(a4)	;a DIE accept already unhooked the
	bne.s	s_6p			;node (and a teardown may have freed
					;an automount-built one by now)
	move.l	DeviceNode(a4),a0
	clr.l	DOL_Task(a0)		;unregister MsgPort
s_6p:
	bsr	_Permit
	bsr	DiskRemChInt
	bsr	CloseAll
	bsr	UnregisterViaPtable	;voluntary exit: clear our mount overlay
s_exit:
	move.l	DosBase(a4),a1
	CALLEXEC CloseLibrary
	bsr	FreeInvTables		;free charset

	moveq.l	#(VarsSizeof+15)>>4,d0
	lsl.l	#4,d0
	move.l	a4,a1
	CALLEXEC FreeMem		;free global vars
s_end:
	moveq.l	#0,d0
	movem.l	(sp)+,d2/a2-a4
	unlk	a5
	rts

DefaultEnvec:
	dc.b	0, 0, 2, 2, 9, 0, 0, 0
	dc.b	0, 79, 5, MEMF_PUBLIC, -1, -2, 0, 0
	dc.b	0, 0, 1
DosName:
	dc.b	'dos.library',0
MfmDevName:
	dc.b	'mfm.device',0
	even

s_tab:
	dc.w	Action5-s_tab		;Action5 to Action34
	dc.w	s_unknown-s_tab
	dc.w	Action7-s_tab
	dc.w	Action8-s_tab
	dc.w	Action9-s_tab
	dc.w	s_unknown-s_tab
	dc.w	s_unknown-s_tab
	dc.w	s_unknown-s_tab
	dc.w	s_unknown-s_tab
	dc.w	s_unknown-s_tab
	dc.w	Action15-s_tab
	dc.w	Action16-s_tab
	dc.w	Action17-s_tab
	dc.w	Action18-s_tab
	dc.w	Action19-s_tab
	dc.w	s_unknown-s_tab
	dc.w	Action21-s_tab
	dc.w	Action22-s_tab
	dc.w	Action23-s_tab
	dc.w	Action24-s_tab
	dc.w	Action25-s_tab
	dc.w	Action26-s_tab
	dc.w	Action27-s_tab
	dc.w	Action28-s_tab
	dc.w	Action29-s_tab
	dc.w	s_unknown-s_tab
	dc.w	Action31-s_tab
	dc.w	s_unknown-s_tab
	dc.w	Action33-s_tab
	dc.w	Action34-s_tab

	dc.w	Action1004-s_tab	;Action1004 to Action1036
	dc.w	Action1005-s_tab
	dc.w	Action1006-s_tab
	dc.w	Action1007-s_tab
	dc.w	Action1008-s_tab
	dc.w	s_unknown-s_tab
	dc.w	s_unknown-s_tab
	dc.w	s_unknown-s_tab
	dc.w	s_unknown-s_tab
	dc.w	s_unknown-s_tab
	dc.w	s_unknown-s_tab
	dc.w	s_unknown-s_tab
	dc.w	s_unknown-s_tab
	dc.w	s_unknown-s_tab
	dc.w	s_unknown-s_tab
	dc.w	s_unknown-s_tab
	dc.w	Action1020-s_tab
	dc.w	s_unknown-s_tab
	dc.w	Action1022-s_tab
	dc.w	Action1023-s_tab
	dc.w	s_unknown-s_tab
	dc.w	s_unknown-s_tab
	dc.w	Action1026-s_tab
	dc.w	s_true-s_tab
	dc.w	Action1028-s_tab
	dc.w	s_unknown-s_tab
	dc.w	Action1030-s_tab
	dc.w	Action1031-s_tab
	dc.w	s_unknown-s_tab
	dc.w	Action1033-s_tab
	dc.w	Action1034-s_tab
	dc.w	s_true-s_tab
	dc.w	Action1036-s_tab

	dc.w	Action4200-s_tab	;Action4200 to Action4202
	dc.w	Action4201-s_tab
	dc.w	s_true-s_tab

;= = top level order service routines  = = = = = = = = = = =
;--- ACTION_DIE --------------------------------------------

Action5:
	tst.w	PleaseUnmount(a4)
	bne.s	a5_ack			;asked twice: the answer stands

	tst.w	InhibitNest(a4)
	bne.s	a5_busy			;somebody owns the raw device

	tst.l	NumLocks(a4)
	bne.s	a5_busy			;clients still hold the volume: we cannot
					; give up its node, so we cannot leave

	move.w	#1,PleaseUnmount(a4)	;enter the shutdown state
;-- unhook the node BEFORE replying: C:Mount SHUTDOWN verifies the
;   shutdown by re-reading dol_Task right after the reply and reports
;   "object in use" while the handler is still hooked (the FFS clears
;   it on accept too). Packets already sent keep draining until the
;   real exit; a new reference through the node starts a fresh handler,
;   which is the intended restart-on-reference behaviour.
	bsr	_Forbid
	move.l	DeviceNode(a4),a0
	clr.l	DOL_Task(a0)
	bsr	_Permit
a5_ack:
	moveq.l	#TRUE,d0		;Res1 = DOSTRUE; Res2 stays 0 (the
					;packet default set at s_domsg) -
					;callers read Res2 as an error code,
					;C:Mount SHUTDOWN prints a nonzero one
	bra.w	s_return

a5_busy:
	move.w	#202,ErrorNum(a4)	;object in use
	moveq.l	#FALSE,d0
	bra.w	s_return

;--- ACTION_CURRENT_VOLUME ---------------------------------

Action7:
	move.l	DP_Arg1(a2),d0
	bsr	CheckXFH		;if valid..
	tst.l	d0
	beq.s	a7_current

	move.l	d0,a0
	move.l	XFH_XLock(a0),a0
	move.l	XL_Volume(a0),d0	;..the disk containing this file
	bra.s	a7_ok
a7_current:
	move.l	VolumeNode(a4),d0	;otherwise, the current disk
a7_ok:
	lsr.l	#2,d0
	move.l	UnitNumber(a4),DP_Res2(a2)
	bra.w	s_return

;--- ACTION_LOCATE_OBJECT ----------------------------------

Action8:
	move.l	DP_Arg1(a2),d0
	bsr	Ok2Read
	move.l	d0,d2
	beq.s	a8_end

	move.l	DP_Arg3(a2),d0
	moveq.l	#EXCLUSIVE_LOCK,d1
	cmp.l	d0,d1
	beq.s	a8_1

	moveq.l	#SHARED_LOCK,d0
a8_1:
	move.l	d0,-(sp)
	move.l	DP_Arg2(a2),-(sp)
	move.l	d2,-(sp)
	move.l	d0,d2
	bsr	LocateObj
	add.w	#12,sp
	tst.l	d0
	beq.s	a8_end

	move.l	d2,-(sp)
	move.l	d0,-(sp)
	bsr	NewLock
	addq.w	#8,sp
a8_end:
	bra.w	s_return

;--- ACTION_RENAME_DISK ------------------------------------

Action9:
	moveq.l	#0,d0
	bsr	Ok2Write
	tst.l	d0
	beq.w	s_return

	move.l	DP_Arg1(a2),-(sp)
	bsr	RenameDisk
	addq.w	#4,sp
	bra.w	s_return

;--- ACTION_FREE_LOCK --------------------------------------

Action15:
	move.l	DP_Arg1(a2),d0
	lsl.l	#2,d0			;dont free..
	beq.s	a15_end			;..implicit root lock

	move.l	d0,a0
	move.l	FL_Key(a0),d2
	move.l	a0,-(sp)
	bsr	FreeLock
	addq.l	#4,sp
	move.l	d2,a1
	bsr	CloseXLock
a15_end:
	moveq.l	#TRUE,d0
	bra.w	s_return

;--- ACTION_DELETE_OBJECT ----------------------------------

Action16:
	move.l	DP_Arg1(a2),d0
	bsr	Ok2Write
	tst.l	d0
	beq.w	s_return

	move.l	DP_Arg2(a2),-(sp)
	move.l	d0,-(sp)
	bsr	DeleteObj
	addq.l	#8,sp
	bra.w	s_return

;--- ACTION_RENAME_OBJECT ----------------------------------

Action17:
	move.l	DP_Arg1(a2),d0
	bsr	Ok2Write
	move.l	d0,d2
	beq.w	s_return

	move.l	DP_Arg3(a2),d0
	bsr	Ok2Write
	tst.l	d0
	beq.w	s_return

	move.l	DP_Arg4(a2),-(sp)
	move.l	d0,-(sp)
	move.l	DP_Arg2(a2),-(sp)
	move.l	d2,-(sp)
	bsr	RenameObj
	add.w	#16,sp
	bra.w	s_return

;--- ACTION_MORE_CACHE -------------------------------------

Action18:
	move.l	DP_Arg1(a2),d0
	add.w	d0,NumBuffers(a4)
	bsr	CacheResize
	move.l	d0,d2
	bsr	ReportGeometry
	move.l	d2,d0
	bra.w	s_return

;--- ACTION_SET_PROTECT ------------------------------------

Action21:
	move.l	DP_Arg2(a2),d0
	bsr	Ok2Write
	tst.l	d0
	beq.w	s_return

	move.l	DP_Arg4(a2),-(sp)
	move.l	DP_Arg3(a2),-(sp)
	move.l	d0,-(sp)
	bsr	SetProtect
	add.w	#12,sp
	bra.w	s_return

;--- ACTION_CREATE_DIR -------------------------------------

Action22:
	move.l	DP_Arg1(a2),d0
	bsr	Ok2Write
	tst.l	d0
	beq.w	s_return

	move.l	DP_Arg2(a2),-(sp)
	move.l	d0,-(sp)
	bsr	MakeDir
	addq.w	#8,sp
	bra.w	a_newlock

;--- ACTION_EXAMINE_OBJECT ---------------------------------

Action23:
	move.l	DP_Arg1(a2),d0
	bsr	Ok2Read
	tst.l	d0
	beq.w	s_return

	move.l	DP_Arg2(a2),d1
	lsl.l	#2,d1
	move.l	d1,-(sp)		;&FileInfoBlock
	move.l	d0,-(sp)		;&XLock
	bsr	ExamineKey
	addq.w	#8,sp
	bra.w	s_return

;--- ACTION_EXAMINE_NEXT -----------------------------------

Action24:
	move.l	DP_Arg1(a2),d0
	bsr	Ok2Read
	tst.l	d0
	beq.w	s_return

	move.l	DP_Arg2(a2),d1
	lsl.l	#2,d1
	move.l	d1,-(sp)		;&FileInfoBlock
	move.l	d0,-(sp)		;&XLock
	bsr	ExamineNext
	addq.w	#8,sp
	bra.w	s_return

;--- ACTION_DISK_INFO --------------------------------------

Action25:
	move.l	DP_Arg1(a2),d0
	lsl.l	#2,d0
	move.l	d0,-(sp)
	bsr	GiveDiskInfo
	addq.l	#4,sp
	bra.w	s_return

;--- ACTION_INFO -------------------------------------------

Action26:
	move.l	DP_Arg1(a2),d0
	bsr	Ok2Read
	tst.l	d0
	beq.w	s_return

	move.l	DP_Arg2(a2),d0
	lsl.l	#2,d0
	move.l	d0,-(sp)
	bsr	GiveDiskInfo
	addq.w	#4,sp
	bra.w	s_return

;--- ACTION_FLUSH ------------------------------------------

Action27:
	moveq.l	#TRUE,d0		;"write immediately"
	bsr	UpdateDisk
	bra.w	s_return

;--- ACTION_SET_COMMENT ------------------------------------

Action28:
	move.l	DP_Arg2(a2),d0
	bsr	Ok2Write
	tst.l	d0
	beq.s	a28_end

	move.l	DP_Arg4(a2),-(sp)
	move.l	DP_Arg3(a2),-(sp)
	move.l	d0,-(sp)
	bsr	SetComment
	add.w	#12,sp
a28_end:
	bra.w	s_return

;--- ACTION_PARENT -----------------------------------------

Action29:
	move.l	DP_Arg1(a2),d0
	lsl.l	#2,d0			;&FileLock
	beq.s	a29_1

	move.l	d0,a0
	move.l	FL_Key(a0),d0
a29_1:
	move.l	d0,a0
	bsr	xParent
	bra.w	a_newlock

;--- ACTION_INHIBIT ----------------------------------------

Action31:
	tst.l	DP_Arg1(a2)
	beq.s	a31_unlock

	tst.w	PleaseUnmount(a4)
	bne.s	a31_nodisk		;shutting down: no new inhibit

	addq.w	#1,InhibitNest(a4)
	bsr	CloseDisk
	move.l	#ID_BUSY,DiskType(a4)
	bra.s	a33_end

a31_unlock:				;DOS V36+ uses this..
	subq.w	#1,InhibitNest(a4)
	bgt.s	a33_end			;..instead of ACTION_DISK_CHANGE
	bmi.s	a33_reset

;--- ACTION_DISK_CHANGE ------------------------------------

Action33:
	bsr	IdentifyDisk
a33_reset:
	clr.w	InhibitNest(a4)
a33_end:
	moveq.l	#TRUE,d0
	bra.w	s_return

a31_nodisk:
	move.w	#226,ErrorNum(a4)	;no disk inserted
	moveq.l	#FALSE,d0
	bra.w	s_return

;--- ACTION_SET_DATE ---------------------------------------

Action34:
	move.l	DP_Arg2(a2),d0
	bsr	Ok2Write
	tst.l	d0
	beq.w	s_return

	move.l	DP_Arg4(a2),-(sp)
	move.l	DP_Arg3(a2),-(sp)
	move.l	d0,-(sp)
	bsr	SetFileDate
	add.w	#12,sp
	bra.w	s_return

;--- ACTION_READ -------------------------------------------

Action82:
	move.l	DP_Arg3(a2),-(sp)	;length
	move.l	DP_Arg2(a2),-(sp)	;&data
	move.l	DP_Arg1(a2),-(sp)	;FH_Arg1 = &FileHandleExtension
	bsr	ReadFromFile
	add.w	#12,sp
	bra.w	s_return

;--- ACTION_WRITE ------------------------------------------

Action87:
	move.l	DP_Arg3(a2),-(sp)	;length
	move.l	DP_Arg2(a2),-(sp)	;&data
	move.l	DP_Arg1(a2),-(sp)	;FH_Arg1 = &FileHandleExtension
	bsr	WriteToFile
	add.w	#12,sp
	bra.w	s_return

;--- ACTION_FINDOUTPUT -------------------------------------

Action1006:
	move.l	DP_Arg2(a2),d0
	bsr	Ok2Write
	tst.l	d0
	beq.w	s_return

;--- ACTION_FINDUPDATE and ACTION_FINDINPUT ----------------

Action1005:
Action1004:
	move.l	DP_Arg2(a2),d0
	bsr	Ok2Read
	tst.l	d0
	beq.s	a1004_end

	move.l	DP_Type(a2),-(sp)
	move.l	DP_Arg3(a2),-(sp)
	move.l	d0,-(sp)
	bsr	OpenFile
	add.w	#12,sp
	tst.l	d0			;&FileHandleExtension
	beq.s	a1004_end

	move.l	DP_Arg1(a2),d1
	lsl.l	#2,d1
	move.l	d1,a0			;&FileHandle supplied by dos.library
	move.l	d0,FH_Arg1(a0)
	addq.l	#1,NumLocks(a4)		;1 more lock
	moveq.l	#TRUE,d0
a1004_end:
	bra.w	s_return

;--- ACTION_END --------------------------------------------

Action1007:
	move.l	DP_Arg1(a2),-(sp)	;copy of FH_Arg1
	bsr	CloseFile
	addq.l	#4,sp
	bra.w	s_return

;--- ACTION_SEEK -------------------------------------------

Action1008:
	move.l	DP_Arg3(a2),-(sp)	;mode
	move.l	DP_Arg2(a2),-(sp)	;position
	move.l	DP_Arg1(a2),-(sp)	;FH_Arg1 = &FileHandleExtension
	bsr	SeekFilePos
	add.w	#12,sp
	bra.w	s_return

;--- ACTION_FORMAT -----------------------------------------

Action1020:
	move.l	DP_Arg2(a2),-(sp)
	move.l	DP_Arg1(a2),-(sp)
	bsr	FormatDisk
	addq.w	#8,sp
	bra.w	s_return

;--- ACTION_SET_FILE_SIZE ----------------------------------

Action1022:
	move.l	DP_Arg3(a2),-(sp)
	move.l	DP_Arg2(a2),-(sp)
	move.l	DP_Arg1(a2),-(sp)
	bsr	SetFileSize
	add.w	#12,sp
	bra.w	s_return

	ifd	RECORDLOCKING
;--- ACTION_LOCK_RECORD ------------------------------------
; a lock that has to wait keeps its packet, GrantRecords, RecordTimeouts
; or FreeFileRecords reply to it

Action2008:
	move.l	DP_Arg1(a2),d0
	bsr	CheckXFH
	move.l	d0,d2
	beq	a2008_wrong
	move.l	d2,a0
	move.l	XFH_XLock(a0),a0
	move.l	VolumeNode(a4),d1
	cmp.l	XL_Volume(a0),d1
	bne	a2008_gone
	moveq.l	#REC_SHARED_IMMED,d1
	cmp.l	DP_Arg4(a2),d1
	bcs	a2008_mode

	moveq.l	#RL_Sizeof,d0
	move.l	#MEMF_PUBLIC+MEMF_CLEAR,d1
	CALLEXEC AllocMem
	tst.l	d0
	beq.s	a2008_nomem
	move.l	d0,a3
	move.l	d2,RL_File(a3)
	move.l	DP_Arg2(a2),RL_Offset(a3)
	move.l	DP_Arg3(a2),RL_Length(a3)
	move.l	DP_Arg4(a2),d2
	moveq.l	#REC_SHARED,d0
	and.w	d2,d0
	move.w	d0,RL_Shared(a3)
	bsr	RecordConflict
	tst.l	d0
	bne.s	a2008_conflict
	bsr	AddRecord
	moveq.l	#TRUE,d0
	bra	s_return

a2008_conflict:
	btst	#0,d2
	bne.s	a2008_collision		;an immediate mode
	tst.l	DP_Arg5(a2)
	beq.s	a2008_timeout
	move.l	a2,RL_Packet(a3)
	bsr	AddRecord
	bsr	StartRecordTimer
	clr.l	DosPacket(a4)
	bra	s_getmsg		;no reply yet

a2008_collision:
	move.w	#241,ErrorNum(a4)	;lock collision
	bra.s	a2008_free
a2008_timeout:
	move.w	#242,ErrorNum(a4)	;lock timeout
a2008_free:
	bsr	FreeRecord
	bra.s	a2008_false
a2008_nomem:
	move.w	#103,ErrorNum(a4)
	bra.s	a2008_false
a2008_mode:
	move.w	#115,ErrorNum(a4)	;bad number
	bra.s	a2008_false
a2008_gone:
	move.w	#218,ErrorNum(a4)	;device not mounted
	bra.s	a2008_false
a2008_wrong:
	move.w	#212,ErrorNum(a4)	;object wrong type
a2008_false:
	moveq.l	#FALSE,d0
	bra	s_return

;--- ACTION_FREE_RECORD ------------------------------------

Action2009:
	movem.l	DP_Arg1(a2),d0-d2	;handle, offset, length
	lea	RecordList(a4),a1
a2009_loop:
	move.l	(a1),a3
	move.l	a3,d3
	beq.s	a2009_none
	tst.l	RL_Packet(a3)
	bne.s	a2009_next
	cmp.l	RL_File(a3),d0
	bne.s	a2009_next
	cmp.l	RL_Offset(a3),d1
	bne.s	a2009_next
	cmp.l	RL_Length(a3),d2
	beq.s	a2009_found
a2009_next:
	lea	RL_Next(a3),a1
	bra.s	a2009_loop
a2009_found:
	move.l	RL_Next(a3),(a1)
	bsr	FreeRecord
	bsr	GrantRecords
	moveq.l	#TRUE,d0
	bra	s_return
a2009_none:
	move.w	#240,ErrorNum(a4)	;record not locked
	moveq.l	#FALSE,d0
	bra	s_return
	endif

;--- ACTION_WRITE_PROTECT ----------------------------------

Action1023:
	move.l	DP_Arg2(a2),d1		;key
	tst.l	DP_Arg1(a2)
	beq.s	a1023_unlock

	tst.w	SoftLocked(a4)
	bne.s	a1023_end		;already locked

	moveq.l	#14,d0
	and.w	NewFlags(a4),d0
	beq.s	a1023_set
	move.l	d1,-(sp)		;preserve the requested key
	moveq.l	#TRUE,d0
	bsr	UpdateDisk		;finish accepted writes before locking
	move.l	(sp)+,d1
	tst.l	d0
	bne.s	a1023_set
	bra.w	s_return		;failed flush: do not claim a successful lock
a1023_set:
	move.w	#-1,SoftLocked(a4)	;"lock active"
	move.l	d1,PassKey(a4)
	moveq.l	#ID_VALIDATED,d0
	moveq.l	#ID_WRITE_PROT,d1
	bra.s	a1023_switch

a1023_unlock:
	tst.w	SoftLocked(a4)
	beq.s	a1023_end		;already unlocked

	move.l	PassKey(a4),d0
	beq.s	a1023_free		;any key..

	cmp.l	d0,d1			;..or only the same we were locked with
	bne.s	a1023_wrongkey
a1023_free:
	clr.w	SoftLocked(a4)		;"lock released"
	tst.w	WriteFault(a4)
	bne.s	a1023_end		;I/O failure still blocks writes
	btst	#1,PhysFlags+1(a4)
	beq.s	a1023_end
	cmp.w	#-2,FATType(a4)
	bne.s	a1023_rw
	tst.l	ExUpper(a4)
	beq.s	a1023_end		;exFAT without its up-case table
a1023_rw:

	moveq.l	#ID_WRITE_PROT,d0
	moveq.l	#ID_VALIDATED,d1
a1023_switch:
	cmp.l	DiskState(a4),d0
	bne.s	a1023_end

	move.l	d1,DiskState(a4)
a1023_end:
	moveq.l	#TRUE,d0
	bra.w	s_return

a1023_wrongkey:
	move.w	#115,ErrorNum(a4)
	moveq.l	#FALSE,d0
	bra.w	s_return

;--- ACTION_FH_FROM_LOCK -----------------------------------

Action1026:
	move.l	DP_Arg2(a2),d0
	lsl.l	#2,d0
	move.l	d0,d2
	beq.s	a1026_end

	move.l	d0,a0
	move.l	FL_Key(a0),d0		;&XLock..
	move.l	DP_Type(a2),-(sp)	;.."use original"
	clr.l	-(sp)
	move.l	d0,-(sp)
	bsr	OpenFile
	add.w	#12,sp
	tst.l	d0			;&FileHandleExtension
	beq.s	a1026_end		;on success..

	move.l	DP_Arg1(a2),d1
	lsl.l	#2,d1
	move.l	d1,a0			;&FileHandle
	move.l	d0,FH_Arg1(a0)
	addq.l	#1,NumLocks(a4)		;1 more lock (freed again by ACTION_END)
	move.l	d2,-(sp)
	bsr	FreeLock		;..free FileLock
	addq.w	#4,sp
	moveq.l	#TRUE,d0
a1026_end:
	bra.w	s_return

;--- ACTION_CHANGE_MODE ------------------------------------

Action1028:
	move.l	DP_Arg3(a2),-(sp)	;new mode
	move.l	DP_Arg2(a2),-(sp)	;(BPTR) object
	move.l	DP_Arg1(a2),-(sp)	;type
	bsr	ChangeMode
	add.w	#12,sp
	bra.w	s_return

;--- ACTION_COPY_DIR ---------------------------------------

Action19:
	move.l	DP_Arg1(a2),d0
	lsl.l	#2,d0
	beq.s	a1031_open

	move.l	d0,a0
	move.l	FL_Key(a0),d0
	bra.s	a1031_open

;--- ACTION_COPY_DIR_FH ------------------------------------

Action1030:
	move.l	DP_Arg1(a2),a0		;&FileHandleExtension
	move.l	XFH_XLock(a0),d0
	bra.s	a1031_open

;--- ACTION_PARENT_FH --------------------------------------

Action1031:
	move.l	DP_Arg1(a2),a0		;&FileHandleExtension
	move.l	XFH_XLock(a0),a0
	move.l	XL_Parent(a0),d0
a1031_open:
	move.l	d0,a0
	bsr	OpenXLock
a_newlock:				;wrap the XLock in d0, if any
	tst.l	d0
	beq.s	a1031_end		;locked exclusively

	pea	(SHARED_LOCK).w
	move.l	d0,-(sp)
	bsr	NewLock
	addq.w	#8,sp
a1031_end:
	bra.w	s_return

;--- ACTION_EXAMINE_ALL ------------------------------------

Action1033:
	move.l	DP_Arg1(a2),d0
	bsr	Ok2Read
	tst.l	d0
	beq.w	s_return

	lea	DP_Arg5+4(a2),a0
	move.l	-(a0),-(sp)
	move.l	-(a0),-(sp)
	move.l	-(a0),-(sp)
	move.l	-(a0),-(sp)
	move.l	d0,-(sp)
	bsr	ExamineAll
	add.w	#20,sp
	bra.w	s_return

;--- ACTION_EXAMINE_FH -------------------------------------

Action1034:
	move.l	DP_Arg1(a2),d0
	beq.s	a1034_end

	move.l	d0,a0			;&FileHandleExtension
	move.l	DP_Arg2(a2),d0
	lsl.l	#2,d0
	move.l	d0,-(sp)		;&FileInfoBlock
	move.l	XFH_XLock(a0),-(sp)
	bsr	ExamineKey
	addq.l	#8,sp
a1034_end:
	bra.w	s_return

;--- ACTION_SET_OWNER, exFAT only --------------------------

Action1036:
	cmp.w	#-2,FATType(a4)
	bne	s_unknown
	move.l	DP_Arg2(a2),d0
	bsr	Ok2Write
	tst.l	d0
	beq.w	s_return

	move.l	DP_Arg4(a2),-(sp)	;UID << 16 + GID
	move.l	DP_Arg3(a2),-(sp)
	move.l	d0,-(sp)
	bsr	SetOwner
	add.w	#12,sp
	bra.w	s_return

;--- ACTION_SERIALIZE_DISK ---------------------------------

Action4200:
	bsr	SerializeDisk
	bra.w	s_return

;--- ACTION_GET_DISK_FSSM ----------------------------------

Action4201:
	move.l	StartupMsg(a4),d0
	bra.w	s_return

;--- Diskwechel-Interrupt ----------------------------------
; a1 <- &GlobaleVariablen

IntCode:
	move.l	a6,-(sp)
	move.l	ExecBase(a1),a6
	addq.l	#1,MediaGeneration(a1)
	move.w	#1,DiskChanged(a1)
	move.l	pr_MsgPort(a1),a0
	moveq.l	#0,d0
	moveq.l	#0,d1
	move.b	MP_SigBit(a0),d1
	bset	d1,d0
	move.l	MP_SigTask(a0),a1
	jsr	Signal(a6)		;Signal() the filesystem task
	move.l	(sp)+,a6
	moveq.l	#0,d0
	rts

;*** externally visible FileLocks **************************
;--- new FileLock ------------------------------------------
; <- struct XLock *object, LONG mode;
; -> BPTR NewLock or 0;

NewLock:
	move.l	a2,-(sp)
	tst.w	PleaseUnmount(a4)
	bne.s	nl_nodisk		;shutting down: no new locks

	moveq.l	#FL_Sizeof,d0
	bsr	AllocSegment
	move.l	d0,a2			;&FileLock..
	tst.l	d0
	beq.s	nl_error		;no memory

	move.l	pr_MsgPort(a4),FL_Task(a2)
	move.l	12(sp),FL_Access(a2)
	move.l	8(sp),a0		;&XLock
	move.l	a0,FL_Key(a2)
	move.l	XL_Volume(a0),d0
	move.l	d0,12(sp)
	lsr.l	#2,d0
	move.l	d0,FL_Volume(a2)	;..init and..
	bsr	_Forbid
	move.l	12(sp),a0
	move.l	DOL_LockList(a0),FL_Link(a2)
	move.l	a2,d0
	lsr.l	#2,d0
	move.l	d0,DOL_LockList(a0)	;..put into Locklist of VolumeNode
	bsr	_Permit
	addq.l	#1,NumLocks(a4)		;1 more lock
nl_end:
	move.l	a2,d0
	lsr.l	#2,d0			;APTR -> BPTR
	move.l	(sp)+,a2
	rts

nl_error:
	move.l	8(sp),a1
	bsr	CloseXLock		;free object on error
	move.w	#103,ErrorNum(a4)
	bra.s	nl_end

nl_nodisk:
	sub.l	a2,a2			;no FileLock
	move.l	8(sp),a1
	bsr	CloseXLock		;give the object back
	move.w	#226,ErrorNum(a4)	;no disk inserted
	bra.s	nl_end

;--- remove FileLock from list and free --------------------
; <- struct FileLock *fl;
; -> BOOL ok;

FreeLock:
	link.w	a5,#0
	movem.l	a2/a3,-(sp)
	move.l	8(a5),a0		;&FileLock
	move.l	FL_Volume(a0),d0
	lsl.l	#2,d0
	move.l	d0,a2			;&VolumeNode
	add.w	#DOL_LockList,a2
	bsr	_Forbid
frl_loop:
	move.l	a2,a3
	move.l	(a2),d0
	lsl.l	#2,d0
	move.l	d0,a2			;&NextFileLock
	beq.s	frl_last		;lock not in list??

	cmp.l	8(a5),a2
	bne.s	frl_loop		;search on

	move.l	(a2),(a3)		;remove FileLock from LockList
frl_last:
	bsr	_Permit
	move.l	a2,d0
	beq.s	frl_end

	move.l	a2,a1
	bsr	FreeSegment		;free lock
	subq.l	#1,NumLocks(a4)		;1 less lock
	moveq.l	#-1,d0
frl_end:
	movem.l	(sp)+,a2/a3
	unlk	a5
	rts

;--- change access mode of existing lock -------------------
; <- LONG type, BPTR object, LONG new mode;
; -> BOOL ok;

ChangeMode:
	move.l	8(sp),d0
	beq.s	chm_wrongtype		;no object??

	lsl.l	#2,d0
	move.l	d0,a0			;&FileLock or &FileHandle
	move.l	4(sp),d0		;type..
	beq.s	chm_lock

	subq.l	#1,d0
	bne.s	chm_wrongtype		;..invalid

	move.l	FH_Arg1(a0),a1		;&FileHandleExtension
	move.l	XFH_XLock(a1),a1	;&XLock
	bra.s	chm_check
chm_lock:
	move.l	FL_Key(a0),a1		;&XLock
chm_check:
	move.w	XL_OpenCnt(a1),d0
	moveq.l	#EXCLUSIVE_LOCK,d1
	cmp.l	12(sp),d1
	bne.s	chm_shared

	subq.w	#1,d0
	bmi.s	chm_ok			;already exclusive
	bgt.s	chm_inuse		;if only 1 user..

	moveq.l	#$18,d0
	and.b	XL_MSDE+MSDE_Flags(a1),d0
	bne.s	chm_inuse		;..of this file..
	bra.s	chm_flip		;.."exclusive access" from now on
chm_shared:
	moveq.l	#SHARED_LOCK,d1
	tst.w	d0
	bpl.s	chm_ok			;already "shared"
chm_flip:
	neg.w	XL_OpenCnt(a1)
chm_ok:
	moveq.l	#TRUE,d0
	tst.l	4(sp)			;for FileLocks..
	bne.s	chm_end

	move.l	d1,FL_Access(a0)	;..remember new mode here too
chm_end:
	rts

chm_inuse:
	move.w	#202,d0
	bra.s	chm_error
chm_wrongtype:
	move.w	#212,d0
chm_error:
	move.w	d0,ErrorNum(a4)
	moveq.l	#FALSE,d0
	bra.s	chm_end

;*** VolumeNode ********************************************
;--- generate standard disk name ---------------------------
; <- struct ExtMSDirEntry *target;

GetDefVolName:
	move.l	d2,-(sp)
	moveq.l	#8,d2
	move.l	SerialNum(a4),d1	;Serial #..
	move.l	8(sp),a1
gdvn_snloop:
	rol.l	#4,d1
	moveq.l	#$f,d0
	and.w	d1,d0
	cmp.w	#10,d0
	bcs.s	gdvn_n1

	addq.w	#7,d0
gdvn_n1:
	add.w	#'0',d0
	move.b	d0,(a1)+		;..as Name
	cmp.w	#5,d2
	bne.s	gdvn_n2

	move.b	#'-',(a1)+		;eg. "12EE-0E39"
gdvn_n2:
	subq.w	#1,d2
	bgt.s	gdvn_snloop

	move.b	#' ',(a1)+		;MSDE_Ext[1]
	move.w	#$2028,(a1)+		;MSDE_Ext[2], MSDE_Flags
	moveq.l	#XMSDE_FullName+1-12,d0
gdvn_sloop:
	ZCLRL	(a1)+,d2		;serial loop left d2 zero
	subq.w	#4,d0
	bgt.s	gdvn_sloop

	move.l	8(sp),a1
	move.w	#$21,MSDE_Date(a1)	;1.1.1980
	move.l	(sp)+,d2
	rts

;--- register current disk with DOS ------------------------
; <- char *BStrName, struct DateStamp *date;
; -> &VolumeNode or 0

MountNewVolume:
	link.w	a5,#-4
	move.l	a2,-(sp)
	move.l	DosBase(a4),a0
	move.l	$22(a0),a1		;&RootNode
	move.l	$18(a1),d0
	lsl.l	#2,d0
	move.l	d0,-4(a5)		;&DosInfo

	moveq.l	#XDOL_Sizeof,d0
	bsr	AllocSegment
	move.l	d0,a2			;&VolumeNode
	tst.l	d0
	beq.s	mnv_error		;no memory

	lea	XDOL_XLockList(a2),a0	;&XLock List
	bsr	InitList

	lea	XDOL_Name(a2),a1	;&Name
	move.l	a1,d0
	lsr.l	#2,d0
	move.l	d0,DOL_Name(a2)		;(BPTR) Name
	move.l	8(a5),a0		;&source (BSTR)
	moveq.l	#0,d0
	move.b	(a0),d0
mnv_loop:
	move.b	(a0)+,(a1)+		;copy length + Name
	subq.w	#1,d0
	bpl.s	mnv_loop

	clr.b	(a1)			;just in case somebody expects a C-String
	moveq.l	#DLT_VOLUME,d0
	move.l	d0,DOL_Type(a2)			;Type "Volume"
	move.l	pr_MsgPort(a4),DOL_Task(a2)	;this FileSystem
	move.l	DiskType(a4),DOL_DiskType(a2)	;hopefully "FAT"
	clr.l	DOL_Unused(a2)

	lea	DOL_VolumeDate(a2),a0
	move.l	12(a5),a1
	move.l	(a1)+,(a0)+		;copy DateStamp
	move.l	(a1)+,(a0)+
	move.l	(a1)+,(a0)+

	bsr	_Forbid
	move.l	-4(a5),a0
	move.l	4(a0),(a2)		;append old list
	move.l	a2,d0
	lsr.l	#2,d0
	move.l	d0,4(a0)		;add to list head
	bsr	_Permit
mnv_end:
	move.l	a2,d0
	move.l	(sp)+,a2
	unlk	a5
	rts

mnv_error:
	move.w	#103,ErrorNum(a4)
	bra.s	mnv_end

;--- update VolumeNode -------------------------------------

TouchVolumeNode:
	movem.l	a2-a3,-(sp)
	move.l	VolumeNode(a4),d0
	beq.s	tvn_end

	move.l	d0,a3			;&DosList
	move.l	RootXLock(a4),d0
	beq.s	tvn_end

	move.l	d0,a2
	add.w	#XL_MSDE,a2		;&MSDirEntry of root dir
	move.l	a2,a0
	lea	XDOL_Name(a3),a1	;&Name
	bsr	GetBName		;Name,..
	move.l	MSDE_CTime(a2),d0
	lea	DOL_VolumeDate(a3),a1
	bsr	Date2Dos		;..date and time
tvn_end:
	movem.l	(sp)+,a2-a3
	rts

;--- unmount disk ------------------------------------------
; <- struct VolumeNode *old;
; -> BOOL ok;

UnMountVolume:
	move.l	a2,-(sp)
	move.l	8(sp),d0
	beq.s	umv_ok			;no VolumeNode, OK

	move.l	d0,a2
	tst.l	DOL_LockList(a2)
	bne.s	umv_error		;error: there still are active FileLocks

	move.l	DosBase(a4),a0
	move.l	$22(a0),a0		;&RootNode
	move.l	$18(a0),d0
	lsl.l	#2,d0
	move.l	d0,a1			;&DosInfo
	addq.l	#4,a1
	bsr	_Forbid
umv_loop:
	move.l	a1,a0
	move.l	(a1),d0
	lsl.l	#2,d0
	move.l	d0,a1			;&nextDosList
	beq.s	umv_last		;not in List??

	cmp.l	a1,a2
	bne.s	umv_loop		;wrong Node, go on

	move.l	(a1),(a0)		;unlink Node
umv_last:
	bsr	_Permit
	move.l	a2,a1
	bsr	FreeSegment		;free Node
	cmp.l	VolumeNode(a4),a2
	bne.s	umv_ok

	clr.l	VolumeNode(a4)		;no zombies please
umv_ok:
	moveq.l	#-1,d0			;"OK"
umv_end:
	move.l	(sp)+,a2
	rts

umv_error:
	moveq.l	#0,d0
	bra.s	umv_end

;--- terminate disk access ---------------------------------
; -> BOOL ok;

CloseDisk:
	bsr	CheckMedia
	beq.s	cd_current
	clr.w	CheckComplete(a4)
	move.w	#1,DiscardBuffers(a4)
cd_current:
	tst.w	PhysFlags(a4)
	beq.w	cd_orphan		;nothing inserted

;-- never call into ptable while dying: UnmountPartitions holds the
;   partition.resource lock across the ACTION_DIE it sent us, so
;   MarkAbsent here would deadlock against it (and it retires the
;   resource entry itself anyway)
	tst.w	PleaseUnmount(a4)
	bne.s	cd_noabsent
	bsr	_sreq_diepend		;ACTION_DIE already queued?
	tst.l	d0
	bne.s	cd_noabsent

	sub.l	a0,a0
	bsr	FsTypeViaPtable		;no volume: no filesystem name
	bsr	MarkAbsentViaPtable	;media gone: clear PRESENT in partition.resource
cd_noabsent:
	move.l	VolumeNode(a4),d0
	beq.w	cd_orphan		;disk was invalid

	move.l	d0,a0
	clr.l	DOL_Task(a0)			;detach from File system
	move.l	pr_MsgPort(a4),DOL_Unused(a0)	;safe re-recognition
	tst.w	DiscardBuffers(a4)
	bne.w	cd_free
	moveq.l	#TRUE,d0
	bsr	UpdateDisk		;flush metadata before publishing counts
cd_free:
	move.w	#1,DiscardBuffers(a4)	;never flush during teardown
	clr.l	BackgroundJob(a4)	;abort background activity
	bsr	TouchVolumeNode
	bsr	FreeFATBuf		;free all block buffers
	bsr	CacheFree
	move.l	RootXLock(a4),a1
	bsr	CloseXLock		;free root dir..
	clr.l	RootXLock(a4)
	tst.l	VolumeNode(a4)
	bne.s	cd_sleep
	bra.s	cd_report
cd_orphan:
	; Failed mounts can own buffers without a DOS volume node.
	move.w	#1,DiscardBuffers(a4)
	clr.l	BackgroundJob(a4)
	bsr	FreeFATBuf
	bsr	CacheFree
	tst.w	PhysFlags(a4)
	beq.s	cd_ok
cd_report:
	clr.w	PhysFlags(a4)
	bsr	ChangeReport
cd_ok:
	moveq.l	#-1,d0			;..and all other dirs, or..
cd_end:
	ZCLRL_INIT d1
	ZCLRW	NewFlags(a4),d1
	ZCLRL	BackgroundJob(a4),d1
	ZCLRW	DiscardBuffers(a4),d1
	ZCLRW	FSInfoUnknown(a4),d1
	ZCLRW	CheckComplete(a4),d1
	ZCLRW	DirtyReady(a4),d1
	ZCLRW	DirtyEligible(a4),d1
	ZCLRW	DirtyCycle(a4),d1
	ZCLRW	DirtyIO(a4),d1
	moveq.l	#ID_NONE,d1
	move.l	d1,DiskType(a4)
	rts

cd_sleep:
	clr.l	VolumeNode(a4)		;..if still open XLock`s..
	clr.w	PhysFlags(a4)
	bsr	ChangeReport
	moveq.l	#0,d0			;..stay in DOS List
	bra.s	cd_end

;--- read disk info ----------------------------------------

IdentifyDisk:
	clr.w	DiskChanged(a4)		;must stay first: we get called again
	clr.w	PartClaimed(a4)		;a refusal holds only until the next
					;identify (card pull must report 226,
					;not a stale 202)
	tst.w	PleaseUnmount(a4)
	bne.s	idd_end			;shutting down: never mount again
	bsr	_sreq_diepend		;ACTION_DIE queued but not processed yet?
	tst.w	d0			;mounting now would grab ptr_Lock, which
	bne.s	idd_end			;the teardown sending the DIE holds

	bsr	CheckMedia
	beq.s	idd_close		;manual DiskChange: flush the same card
	moveq.l	#-2,d0			;maybe except "motor off"..
	and.w	NewFlags(a4),d0
	beq.s	idd_doit		;..everything was already done

	pea	(TDERR_DISKCHANGED).w
	bsr	DoRequest		;otherwise show warning..
	addq.l	#4,sp
	; A reinserted card starts a new mount, even after "repeat".
idd_doit:
	clr.w	FSInfoUnknown(a4)
	move.w	#1,DiscardBuffers(a4)
	clr.w	CheckComplete(a4)
	clr.w	FSInfoDirty(a4)	;old counts do not belong to this card
idd_close:
	bsr	CloseDisk
	bsr	OpenDisk
idd_end:
	rts

;--- recognize and mount disk ------------------------------
; -> &VolumeNode or 0

OD_KEY		= -8
OD_NAMEBUF	= -20
OD_ROOTDATE	= -24
OD_DOSDATE	= -36
OD_MSDEBUF	= -36-XMSDE_Sizeof

OpenDisk:
	ZCLRL_INIT d0
	ZCLRL	BackgroundJob(a4),d0
	ZCLRL	BackgroundData(a4),d0
	ZCLRL	FreeClusters(a4),d0
	ZCLRL	NextFreeCluster(a4),d0
	ZCLRW	NewFlags(a4),d0
	ZCLRW	FSInfoUnknown(a4),d0
	ZCLRW	CheckComplete(a4),d0
	ZCLRW	WriteFault(a4),d0
	ZCLRW	FSInfoDirty(a4),d0
	ZCLRW	ScanActive(a4),d0
	ZCLRW	DiscardBuffers(a4),d0
	ZCLRW	DirtyReady(a4),d0
	ZCLRW	DirtyEligible(a4),d0
	ZCLRW	DirtyCycle(a4),d0
	ZCLRW	DirtyIO(a4),d0
	ZCLRL	ReadFailures(a4),d0
	ZCLRL	FSInfoBlock(a4),d0
	move.l	MediaGeneration(a4),MountGeneration(a4)
	link.w	a5,#OD_MSDEBUF
	move.l	a2,-(sp)

	move.b	#1,NoRequest(a4)	;no read error requesters
	sub.l	a2,a2			;default: error
	tst.w	InhibitNest(a4)
	bne.w	od_end			;we are sleeping

;- - get disk name - - - - - - - - - - - - - - - - - - - - -

	bsr	GetDiskParams
	move.w	d0,PhysFlags(a4)
	beq.w	od_end			;no disk

	btst	#3,d0
	beq.w	od_report		;invalid disk

	bsr	ReadFAT			;get FAT
	tst.l	d0
	bne.s	od_label

	and.w	#$fff7,PhysFlags(a4)	;whistle back for..
	move.l	#ID_NDOS,DiskType(a4)	;..Amiga reformatted ZIP disk
	bra.w	od_report
od_label:
	cmp.w	#-2,FATType(a4)
	bne	od_notexfat
	bsr	ExFatMount
od_notexfat:
	move.l	RootCluster(a4),d0
	bsr	Cluster2Block
	move.l	d0,OD_KEY(a5)
	clr.w	OD_KEY+4(a5)
	lea	OD_MSDEBUF(a5),a2	;optimize
od_eloop:
	move.l	a2,-(sp)
	pea	OD_KEY(a5)
	bsr	ReadXMSDE
	addq.w	#8,sp
	tst.w	d0
	beq.s	od_standard		;root dir ends here,..

	move.b	(a2),d0
	beq.s	od_standard		;..no disk name found,..

	cmp.b	#MSDEB_DELETED,d0
	beq.s	od_eloop

	btst	#3,MSDE_Flags(a2)
	beq.s	od_eloop
	move.l	#"    ",d0
	cmp.l	(a2),d0
	bne.s	od_found
	cmp.l	4(a2),d0
	bne.s	od_found
	cmp.w	8(a2),d0
	bne.s	od_found
	cmp.b	10(a2),d0
	bne.s	od_found		;a blank label names nothing

od_standard:
	tst.l	SerialNum(a4)
	bne.s	od_stdok		;invalid Serial #..

	btst	#1,PhysFlags+1(a4)
	beq.s	od_stdok		;..when writable..

	bsr	TouchBootBlock		;..fix it now
od_stdok:
	move.l	a2,-(sp)
	bsr	GetDefVolName		;..generic standard name
	addq.l	#4,sp

od_found:
	clr.w	XMSDE_FNLength(a2)	;a label is no long name
	move.l	a2,a0
	lea	OD_NAMEBUF(a5),a1
	bsr	GetBName		;Name,..
	move.l	MSDE_Time(a2),d0
	move.l	d0,MSDE_CTime(a2)
	lea	OD_DOSDATE(a5),a1
	bsr	Date2Dos		;..date and time

;- - register disk with DOS  - - - - - - - - - - - - - - - -

	move.l	DosBase(a4),a0
	move.l	$22(a0),a1		;&Rootnode
	move.l	$18(a1),d0
	lsl.l	#2,d0
	move.l	d0,a2			;&DosInfo
	addq.l	#4,a2
	bsr	_Forbid
od_loop:
	move.l	(a2),d0
	lsl.l	#2,d0
	move.l	d0,a2			;&nextDosList
	beq.s	od_last			;not in List

	moveq.l	#DLT_VOLUME,d0
	cmp.l	DOL_Type(a2),d0
	bne.s	od_loop			;scan for volumes only

	move.l	DOL_Name(a2),d0
	lsl.l	#2,d0
	move.l	d0,a0			;&found Name
	lea	OD_NAMEBUF(a5),a1	;&searched Name (both BCPL strings)
	moveq.l	#0,d0
	move.b	(a0),d0
od_nloop:
	cmpm.b	(a1)+,(a0)+
	dbne	d0,od_nloop
	bne.s	od_loop			;wrong Name

	lea	DOL_VolumeDate(a2),a0
	lea	OD_DOSDATE(a5),a1
	moveq.l	#2,d0
od_dloop:
	cmpm.l	(a1)+,(a0)+
	dbne	d0,od_dloop
	bne.s	od_loop			;wrong date

	tst.l	DOL_Task(a2)
	bne.s	od_loop			;already in use??

	move.l	DOL_Unused(a2),d0
	cmp.l	pr_MsgPort(a4),d0	;a foreign handler..
	bne.s	od_loop			;..is looting us!!!

	clr.l	DOL_Unused(a2)
od_last:
	bsr	_Permit
	move.l	a2,d0
	bne.s	od_ready

	pea	OD_DOSDATE(a5)		;&date
	pea	OD_NAMEBUF(a5)		;&Name
	bsr	MountNewVolume		;new VolumeNode
	addq.l	#8,sp
	move.l	d0,a2
od_ready:
	move.l	a2,VolumeNode(a4)
	beq.s	od_end			;error

	move.l	pr_MsgPort(a4),DOL_Task(a2)	;connect File system
	lea	XDOL_Name+1(a2),a0
	lea	LastVolName(a4),a1
	bsr	StrCopy			;for DoRequest()

;- - start XLock`s - - - - - - - - - - - - - - - - - - - - -

	pea	(SHARED_LOCK).w
	pea	OD_MSDEBUF(a5)
	clr.l	-(sp)
	bsr	xLock
	add.w	#12,sp
	move.l	d0,RootXLock(a4)
od_report:
	bsr	ChangeReport		;report success
od_end:
	clr.b	NoRequest(a4)		;reenable read/write error reqs
	move.l	a2,d0

	move.l	(sp)+,a2
	unlk	a5
	rts

;--- check object read permission --------------------------
; d0 <- (BPTR)FileLock;
; d0 -> struct XLock *xl or 0;

Ok2Read:
	lsl.l	#2,d0			;&FileLock..
	bne.s	o2r_lock		;..valid

	move.l	RootXLock(a4),d0
	bne.s	o2r_end			;no Lock -> current disk

	move.l	DiskType(a4),d1
	addq.l	#-ID_NONE,d1
	beq.s	o2r_nodisk
	bra.s	o2r_nodos
o2r_lock:
	move.l	d0,a0
	move.l	FL_Volume(a0),d0
	lsl.l	#2,d0
	cmp.l	VolumeNode(a4),d0
	bne.s	o2r_notmounted

	move.l	FL_Key(a0),d0
o2r_end:
	rts

;- - error codes shared with Ok2Write()  - - - - - - - - - -

o2r_readonly:
	move.w	#214,d0
	bra.s	o2r_error
o2r_notmounted:
	move.w	#218,d0
	bra.s	o2r_error
o2r_nodisk:
	move.w	#226,d0
	bra.s	o2r_claim
o2r_nodos:
	move.w	#225,d0
o2r_claim:				;refused partition (mounted by another
	cmp.w	#1,PartClaimed(a4)	;handler, PEB_MOUNTUSED clear): report
	bne.s	o2r_error		;"object in use" instead of a misleading
	move.w	#202,d0			;no-disk / not-a-DOS-disk
o2r_error:
	move.w	d0,ErrorNum(a4)
	moveq.l	#0,d0
	bra.s	o2r_end

;--- check object write permission -------------------------
; d0 <- (BPTR)FileLock;
; d0 -> struct XLock *xl or 0;

Ok2Write:
	bsr	Ok2Read
	tst.l	d0
	beq.s	o2r_end

	bsr	CheckMedia
	bne.w	o2r_notmounted
	tst.w	WriteFault(a4)
	bne.w	o2r_readonly
	moveq.l	#ID_VALIDATED,d1
	cmp.l	DiskState(a4),d1
	bne.s	o2r_readonly

	rts

;*** DOS communication *************************************
;--- reply order -------------------------------------------
; a0 <- struct DosPacket *pkt;

ReplyDosPacket:
	move.l	DP_Message(a0),a1
	move.l	DP_MsgPort(a0),d0	  ;&ReplyPort (DOS)
	move.l	pr_MsgPort(a4),DP_MsgPort(a0) ;return Packet here later
	move.l	a0,LN_Name(a1)		  ;link Msg -> Packet
	move.l	d0,a0
	move.l	ExecBase(a4),a6
	jmp	PutMsg(a6)

;--- BStr -> disk name -------------------------------------
; a0 <- BPTR_BSTR Name
; a1 <- char &msde[12]
; d0 -> BOOL ok

BStr2DiskName:
	movem.l	d2/a2,-(sp)
	move.l	a1,a2			;&target
	move.l	a0,d0
	beq.s	b2d_end			;no Name

	lsl.l	#2,d0
	move.l	d0,a1			;&BSTR
	moveq.l	#0,d0
	move.b	(a1)+,d0
	beq.s	b2d_end			;empty Name

	move.w	d0,d1
	moveq.l	#11-1,d2
b2d_loop:
	moveq.l	#' ',d0			;space pad
	subq.w	#1,d1
	bmi.s	b2d_char

	move.b	(a1)+,d0		;char..
	bsr	Char2MS			;..convert and..
b2d_char:
	move.b	d0,(a2)+		;..write
	dbf	d2,b2d_loop

	move.b	#$28,(a2)		;MSDE_Flags
	sub.w	#11,a2
	cmp.b	#$e5,(a2)		;special case Name[0] = MSDE_DELETED
	bne.s	b2d_ok

	move.b	#$05,(a2)
b2d_ok:
	moveq.l	#TRUE,d0
b2d_end:
	movem.l	(sp)+,d2/a2
	rts

;--- convert 1 charAmiga -> uppercase PC437 ---------------
;preserve d1, a1
; d0 <-> int char;

Char2MS:
	cmp.b	#'a',d0
	bcs.s	c2ms_check

	cmp.b	#'z'+1,d0
	bcs.s	c2ms_upcase

	tst.b	d0
	bmi.s	c2ms_special
c2ms_end:
	rts

c2ms_upcase:
	bclr	#5,d0			;toUpper
	bra.s	c2ms_end

c2ms_check:
	cmp.b	#'.',d0
	bne.s	c2ms_end
c2ms_block:
	moveq.l	#'_',d0
	bra.s	c2ms_end

c2ms_special:
	sub.b	#$a0,d0
	bcs.s	c2ms_block

	tst.l	OemPage(a4)
	beq.s	c2ms_raw

	ext.w	d0
	move.l	OemPage(a4),a0
	move.b	(a0,d0.w),d0		;$a0..$ff -> upper case OEM
	bra.s	c2ms_end
c2ms_raw:
	add.b	#$a0,d0			;no table: the Amiga char,..
	btst	#6,d0
	beq.s	c2ms_end

	and.b	#$df,d0			;..$e0..$ff to upper case
	bra.s	c2ms_end

;--- convert C-String PC437 -> Amiga -----------------------
; a0 <- &String

StrPc2Amiga:
	move.l	InvOemPage(a4),d1
	beq.s	sp2a_end

	move.l	d1,a1
	sub.w	#128,a1
	moveq.l	#0,d0
sp2a_loop:
	move.b	(a0)+,d0
	bgt.s	sp2a_loop		;no special char
	beq.s	sp2a_end		;string end

	move.b	(a1,d0.l),-1(a0)	;replace char
	bra.s	sp2a_loop
sp2a_end:
	rts

;--- extract 1 path component and convert Amiga -> MS ------
; a0 <-> &source
; a1 <-  &dest
; d0  -> 0 (OK), -1 ("parent dir")

MakeShortName:
	movem.l	d2-d5/a2-a3,-(sp)
	cmp.b	#'/',(a0)
	beq.w	msn_parent		;relative path: to parent

	move.l	a1,a3			;&target
	move.l	a1,d2			;&Name extension
	moveq.l	#11,d3			;up to 11 chars
	moveq.l	#0,d4			;count dots
	bra.s	msn_start
msn_mark:
	moveq.l	#3,d4			;"does not fit in 8.3"
msn_loop:
	move.b	(a0),d0
	beq.w	msn_pass2		;until the end..

	addq.l	#1,a0
	cmp.b	#'/',d0
msn_slash:
	beq.w	msn_pass2		;..or next component

	cmp.b	#'.',d0
	bne.s	msn_char		;printable char
msn_period:
	addq.w	#3,d4			;count dots
msn_start:
	move.b	(a0),d0
	beq.w	msn_pass2

	addq.l	#1,a0
	cmp.b	#'/',d0
	beq.s	msn_slash		;on to msn_pass2

	cmp.b	#'.',d0
	beq.s	msn_period		;several dots in a row

	cmp.w	#3,d3
	bcc.s	msn_p1

	lea	8(a3),a1		;Name up to 8 chars
	moveq.l	#3,d3
	moveq.l	#3,d4
msn_p1:
	move.l	a1,d2			;&next Name ext
	subq.w	#2,d4
msn_char:
	cmp.b	#' ',d0
	beq.s	msn_mark		;remove spaces

	tst.w	d3
	beq.s	msn_mark		;up to 11 total chars

	tst.b	d0
	bmi.s	msn_table		;special chars

	cmp.b	#'a',d0
	bcs.s	msn_c1

	cmp.b	#'z'+1,d0
	bcc.s	msn_c1

	and.b	#$df,d0			;toUpper
msn_c1:
	cmp.b	EscChar(a4),d0
	beq.s	msn_pct
	lea	msn_chars(pc),a2
	moveq.l	#0,d1
	move.b	d0,d1
	lsr.w	#3,d1
	add.w	d1,a2
	moveq.l	#7,d1
	and.b	d0,d1
	btst	d1,(a2)
	beq.s	msn_write
msn_underscore:
	moveq.l	#'_',d0			;invalid char
	moveq.l	#3,d4
msn_write:
	move.b	d0,(a1)+		;write char
	subq.w	#1,d3
	bra.s	msn_loop
msn_pct:
	cmp.b	(a0),d0
	beq.s	msn_pair
	exg	a0,a1
	bsr	ExParseEscape
	exg	a0,a1
	tst.l	d0
	bpl.s	msn_underscore		;an escape: a character outside the code page
	move.b	EscChar(a4),d0
	bra.s	msn_write
msn_pair:
	addq.l	#1,a0			;%% is one %
	bra.s	msn_write
msn_table:
	sub.b	#$a0,d0
	bcs.s	msn_underscore

	move.l	OemPage(a4),d1
	beq.s	msn_t2

	move.l	d1,a2
	ext.w	d0
	move.b	(a2,d0.w),d0		;$a0..$ff -> upper case OEM
	bmi.s	msn_write

	moveq.l	#3,d4
	bra.s	msn_write
msn_t2:
	add.b	#$a0,d0			;no table: the Amiga char,..
	btst	#6,d0
	beq.s	msn_write

	and.b	#$df,d0			;..$e0..$ff to upper case
	bra.s	msn_write

msn_pass2:
	move.l	a0,d5			;save &source
	cmp.l	d2,a3
	bne.s	msn_ext			;no extension,..

	move.l	a1,d2			;..everything as Name
msn_ext:
	move.l	d2,a0			;&Name extension,..
	move.l	#"    ",d0
	move.l	a1,d1
	sub.l	d2,d1			;..and its length..
	beq.s	msn_ewrite

	moveq.l	#3,d3
	cmp.w	d1,d3
	bcc.s	msn_e1

	move.w	d3,d1			;..limit to 3 chars
	moveq.l	#3,d4
msn_e1:
	add.w	d1,a0
msn_eloop:
	move.b	-(a0),d0
	ror.l	#8,d0
	subq.w	#1,d1
	bgt.s	msn_eloop
msn_ewrite:
	move.l	d0,8(a3)		;copy ext to end
	move.l	d2,a0
	moveq.l	#8,d1
	add.l	a3,d1
	sub.l	d2,d1
	move.w	d1,d3
	bmi.s	msn_num
	beq.s	msn_3			;pad Name with..
msn_2:
	move.b	d0,(a0)+		;..spaces
	subq.w	#1,d1
	bgt.s	msn_2
msn_3:
	tst.w	d4
	bmi.s	msn_ready		;fits to 8.3..
msn_num:
	move.l	d2,a0
	subq.w	#2,d3
	bpl.s	msn_4

	add.w	d3,a0
msn_4:
	move.b	#'~',(a0)+
	move.b	#'1',(a0)		;..or append a version #
msn_ready:
	cmp.b	#$e5,(a3)		;special case 1. char = MSDEB_DELETED
	bne.s	msn_5

	move.b	#$05,(a3)
msn_5:
	move.l	d5,a0
	moveq.l	#0,d0
msn_end:
	movem.l	(sp)+,d2-d5/a2-a3
	rts

msn_parent:
	addq.l	#1,a0
	moveq.l	#-1,d0
	bra.s	msn_end

msn_chars:
	dc.l	-1,$04dc00fc,$00000038,$00000010

;--- find a unique standard name ---------------------------
; <- ULONG DirStartBlock, char &StdName[11];

UniqueStdName:
	link.w	a5,#-4
	movem.l	d2-d3/a2,-(sp)

;- - check already used standard names - - - - - - - - - - -

	move.l	12(a5),a0
	bsr	usn_bump
usn_rescan:
	clr.l	-4(a5)
	move.l	8(a5),d2
	moveq.l	#0,d3
usn_block:
	move.l	d2,d0
	beq.s	usn_done		;thats it!!

	bsr	ReadDirBlock
	tst.l	d0
	beq.s	usn_end			;read error

	move.l	d0,a2			;&Block contents
usn_entry:
	move.b	(a2),d0
	beq.s	usn_done		;dir end

	cmp.b	#MSDEB_DELETED,d0	;dir already densified,..
	beq.s	usn_done		;..stop scanning here

	btst	#3,MSDE_Flags(a2)	;long names and disk name..
	bne.s	usn_next		;..dont matter

	move.l	a2,a0
	move.l	12(a5),a1
	move.l	(a0)+,d0
	cmp.l	(a1)+,d0
	bne.s	usn_next		;if name already used..

	move.l	(a0)+,d0
	cmp.l	(a1)+,d0
	bne.s	usn_next

	move.w	(a0)+,d0
	cmp.w	(a1)+,d0
	bne.s	usn_next

	move.b	(a0),d0
	cmp.b	(a1),d0
	bne.s	usn_next

	move.w	#-1,-4(a5)
	move.l	12(a5),a0
	bsr	usn_bump		;..bump version
usn_next:
	add.w	#MSDE_Sizeof,a2
	bsr	NextMSDE
	tst.w	d3
	bne.s	usn_entry
	bra.s	usn_block
usn_done:
	tst.w	-4(a5)
	bne.s	usn_rescan
	moveq.l	#TRUE,d0
usn_end:
	movem.l	(sp)+,d2-d3/a2
	unlk	a5
	rts

;- - bump version  - - - - - - - - - - - - - - - - - - - - -
; a0 <- &StdName[11]

usn_bump:
	move.l	d2,-(sp)
	addq.l	#8,a0			;&Name[7]+1
	moveq.l	#7,d0
usn_beloop:
	cmp.b	#' ',-(a0)		;end search
	dbne	d0,usn_beloop

	move.w	d0,d2			;Offset and..
	move.l	a0,a1			;..&last char
usn_bdigit:
	move.b	(a0),d1
	cmp.b	#'0',d1
	bcs.s	usn_badd		;if no version..

	cmp.b	#'9',d1
	beq.s	usn_bcarry
	bcc.s	usn_badd		;..append a "1"

	addq.b	#1,d1			;1 up ("INDEX~1" -> "INDEX~2")..
	move.b	d1,(a0)
	bra.s	usn_bend		;..OK, thats already it.
usn_bcarry:
	move.b	#'0',(a0)		;carry otherwise
	subq.l	#1,a0
	subq.w	#1,d0
	bpl.s	usn_bdigit		;"HALLO~29" -> "HALLO~30"
usn_badd:
	cmp.w	#7,d2			;if enough room,..
	blt.s	usn_bashift		;..enlarge Name for new digit

	subq.w	#1,d0
	bmi.s	usn_bend		;not enough room for..

	move.b	#'~',-1(a0)		;..1 more digit
	bra.s	usn_ba2			;"HASEN~99" -> "HASE~100"
usn_bashift:
	addq.l	#1,a1
	move.b	#'0',(a1)		;append a 0
	addq.l	#1,a0			;"TOR~99" -> "TOR~100"
usn_ba2:
	move.b	#'1',(a0)		;the new digit
usn_bend:
	move.l	(sp)+,d2
	rts

;--- Fill Disk-Info-Block --------------------------------
; <- struct InfoData *target;
; -> BOOL ok;

GiveDiskInfo:
	move.l	4(sp),a0		;&target

	clr.l	ID_NumSoftErrors(a0)
	move.l	UnitNumber(a4),ID_UnitNumber(a0)
	move.l	DiskState(a4),ID_DiskState(a0)
	move.l	DiskType(a4),ID_DiskType(a0)

	;Parked (inhibited, e.g. by the device on a card pull) with no
	;medium in the drive: say "no disk" rather than "busy", so that
	;Workbench drops the icon instead of showing "<dev>: Busy".
	cmp.l	#ID_BUSY,DiskType(a4)
	bne.s	gdi_2
	tst.w	InhibitNest(a4)
	beq.s	gdi_2
	movem.l	a0/a2,-(sp)
	move.l	DiskRequest(a4),a2	;TD_CHANGESTATE only: unlike DiskStatus
	move.w	#TD_CHANGESTATE,IO_Command(a2)	;it changes no state
	move.l	a2,a1
	bsr	SafeDoIO
	tst.b	d0
	bne.s	gdi_3			;not answered: keep "busy"
	tst.l	IO_Actual(a2)
	beq.s	gdi_3			;a medium is in
	move.l	(sp),a0
	moveq.l	#ID_NONE,d0		;ID_NO_DISK_PRESENT
	move.l	d0,ID_DiskType(a0)
gdi_3:
	movem.l	(sp)+,a0/a2
gdi_2:
	move.l	VolumeNode(a4),d0
	lsr.l	#2,d0
	move.l	d0,ID_VolumeNode(a0)	;BPTR

	move.l	NumLocks(a4),d0
	beq.s	gdi_1

	moveq.l	#1,d0
gdi_1:
	move.l	d0,ID_InUse(a0)		;"still referenced"

	move.l	DosType(a4),d1
	cmp.l	DiskType(a4),d1
	bne.s	gdi_ndos		;Disk invalid

	move.l	#ID_DOS,ID_DiskType(a0)	;intentionally incorrect for Workbench..
					;..and info shell tool
	move.l	FreeClusters(a4),d0
	move.w	ClusterShift(a4),d1
	lsl.l	d1,d0			;..# of free blocks
	move.l	TotalBlocks(a4),d1
	move.l	d1,ID_NumBlocks(a0)
	sub.l	d0,d1
	move.l	d1,ID_BlocksUsed(a0)
	moveq.l	#0,d0
	move.w	BlockSize(a4),d0
	move.l	d0,ID_BytesPerBlock(a0)
gdi_end:
	moveq.l	#TRUE,d0
	rts

gdi_ndos:
	ZCLRL_INIT d0
	ZCLRL	ID_NumBlocks(a0),d0
	ZCLRL	ID_BlocksUsed(a0),d0
	ZCLRL	ID_BytesPerBlock(a0),d0
	bra.s	gdi_end

;--- copy DOS environment vector ---------------------------
; a0 <- &source
; a1 <- &target

CopyDosEnvec:
	move.l	(a0)+,d0		;# longwords in source..
	move.l	(a1)+,d1		;..and target
	cmp.l	d0,d1
	bcc.s	cde_loop

	move.l	d1,d0			;min(slength, tlength)
cde_loop:
	move.l	(a0)+,(a1)+
	subq.l	#1,d0
	bgt.s	cde_loop

	rts

;*** system resources **************************************
;--- get memory segment ------------------------------------
; d0 <- LONG lengthInBytes;
; d0 -> struct Segment *New or 0

AllocSegment:
	move.l	d2,-(sp)
	addq.l	#4,d0
	move.l	d0,d2
	move.l	#MEMF_PUBLIC+MEMF_CLEAR,d1
	CALLEXEC AllocMem
	tst.l	d0
	beq.s	as_end

	move.l	d0,a0
	move.l	d2,(a0)+		;remember length at offset -4
	move.l	a0,d0
as_end:
	move.l	(sp)+,d2
	rts

;--- free again --------------------------------------------
; a1 <- struct Segment *old

FreeSegment:
	move.l	-(a1),d0
	CALLEXEC FreeMem
	rts

;--- terminate disk device access --------------------------
; a1 <- struct IORequest **old;

ShutdownDevice:
	move.l	a2,-(sp)
	move.l	a1,a2			;&&IORequest
	move.l	(a2),d0
	beq.s	sdd_end			;no Request

	move.l	d0,a1
	tst.l	IO_Device(a1)
	beq.s	sdd_free

; commented out for corrupting memory
;	CALLEXEC WaitIO			;finish last access
;	move.l	(a2),a1

	CALLEXEC CloseDevice
sdd_free:
	move.l	(a2),a1
	bsr	FreeMsg
	clr.l	(a2)
sdd_end:
	move.l	(sp)+,a2
	rts

;--- general shutdown --------------------------------------

CloseAll:
	lea	InputRequest(a4),a1
	bsr	ShutdownDevice
	lea	TimeRequest(a4),a1
	bsr	ShutdownDevice
	lea	DiskRequest(a4),a1
	bsr	ShutdownDevice

	move.l	ReplyPort(a4),a1
	bsr	FreeMsgPort
	clr.l	ReplyPort(a4)

	move.l	IntBase(a4),d0
	beq.s	ca_1

	move.l	d0,a1
	CALLEXEC CloseLibrary
	clr.l	IntBase(a4)
ca_1:
	move.l	GrafBase(a4),d0
	beq.s	ca_end

	move.l	d0,a1
	CALLEXEC CloseLibrary
	clr.l	GrafBase(a4)
ca_end:
	rts

;--- general opening ---------------------------------------
; d0 -> error code or 0

OpenAll:
	movem.l	d4/a2,-(sp)
	moveq.l	#103,d4			;"no mem"
	tst.l	DosBase(a4)
	beq.w	oa_err

	bsr	CacheInit
	bsr	AllocMsgPort
	move.l	d0,ReplyPort(a4)	;for *.device replies
	beq.w	oa_err

	move.l	d0,a0			;&ReplyPort
	move.l	pr_MsgPort(a4),a1
	moveq.l	#0,d0
	moveq.l	#0,d1
	move.b	MP_SigBit(a0),d0
	bset	d0,d1
	move.b	MP_SigBit(a1),d0
	bset	d0,d1
	move.l	d1,SignalSet(a4)

;- - disk device - - - - - - - - - - - - - - - - - - - - - -

	moveq.l	#IO_Sizeof,d0
	bsr	AllocMsg
	move.l	d0,DiskRequest(a4)
	beq.w	oa_err

	moveq.l	#115,d4			;"invalid parameters"
	movem.l	d2-d7/a2-a5,-(sp)	;workaround for..
	move.l	DevName(a4),a0
	move.l	UnitNumber(a4),d0
	move.l	DiskRequest(a4),a1
	move.l	DeviceFlags(a4),d1
	CALLEXEC OpenDevice
	movem.l	(sp)+,d2-d7/a2-a5	;..buggy devices
	tst.w	d0
	bne.w	oa_err

	tst.b	PartitionSelector(a4)
	seq	d0
	and.w	#1,d0			;selector 0 (whole disk) = "use ETD"
	or.w	#$4008,d0		;enable TD_UPDATE and exFAT; the date
					;options (d/D) default off, Control
					;"+d+D" turns them on
	move.w	d0,CmdFlags(a4)
	move.l	EnvecBuf+DE_Control(a4),d0
	lsl.l	#2,d0
	beq.s	oa_1

	addq.l	#1,d0
	move.l	d0,a0
	bsr	SetOptions
oa_1:
	move.l	DiskRequest(a4),a1
	move.w	#NSCMD_DEVICEQUERY,IO_Command(a1)
	lea	QueryResult(a4),a0
	move.l	a0,IO_Data(a1)
	moveq.l	#QR_Sizeof,d0
	move.l	d0,IO_Length(a1)
	bsr	SafeDoIO
	tst.b	d0
	bne.s	oa_cend			;no NSD

	move.l	DiskRequest(a4),a1
	moveq.l	#QR_Sizeof,d0
	cmp.l	IO_Actual(a1),d0
	bne.s	oa_cend			;invalid..

	cmp.l	QueryResult+QR_SizeAvailable(a4),d0
	bne.s	oa_cend			;..reply

	cmp.w	#NSDEVTYPE_TRACKDISK,QueryResult+QR_DeviceType(a4)
	bne.w	oa_err			;no xxdisk.device

	move.l	QueryResult+QR_SupportedCmds(a4),d0
	beq.s	oa_cend

	move.l	d0,a0			;&list of supported commands
	moveq.l	#-4,d1
	and.w	CmdFlags(a4),d1
oa_cscan:
	move.w	(a0)+,d0
	beq.s	oa_cok

	cmp.w	#ETD_READ,d0
	bne.s	oa_2

	or.w	#1,d1			;"ETD available"
oa_2:
	cmp.w	#NSCMD_TD_READ64,d0
	bne.s	oa_3

	or.w	#2,d1			;"TD64 available"
oa_3:
	cmp.w	#"TJ",d0
	bne.s	oa_4

	or.w	#16,d1			;TJ. extensions available"
oa_4:
	bra.s	oa_cscan
oa_cok:
	move.w	d1,CmdFlags(a4)
oa_cend:

;- - timer.device - - - - - - - - - - - - - - - - - - - - -

	moveq.l	#103,d4			;"no mem"
	moveq.l	#TR_Sizeof,d0
	move.l	ReplyPort(a4),a0
	bsr	AllocMsg
	move.l	d0,TimeRequest(a4)
	beq.w	oa_err

	move.l	d0,a1
	lea	TimerName(pc),a0
	moveq.l	#UNIT_VBLANK,d0
	moveq.l	#0,d1
	CALLEXEC OpenDevice
	tst.w	d0
	bne.w	oa_err

	move.l	TimeRequest(a4),a1
	move.w	#TR_ADDREQUEST,IO_Command(a1)
	clr.l	TR_Seconds(a1)
	move.l	#200000,TR_Micros(a1)	;wait 0.2 seconds..
	CALLEXEC DoIO			;..for some disk.devices readying

	move.l	TimeRequest(a4),a0
	move.b	#IOF_QUICK,IO_Flags(a0)	;WaitIO() sees Request finished
	move.b	#NT_FREEMSG,LN_Type(a0)	;and AROS WaitIO() does not Remove() it

;- - input.device and intuition.library - - - - - - - - - -

	moveq.l	#IO_SimpleSizeof,d0
	move.l	ReplyPort(a4),a0
	bsr	AllocMsg
	move.l	d0,InputRequest(a4)
	beq.s	oa_err

	move.l	d0,a1
	lea	InputName(pc),a0
	moveq.l	#0,d0
	moveq.l	#0,d1
	CALLEXEC OpenDevice
	tst.w	d0
	bne.s	oa_err

	move.l	InputRequest(a4),a0
	move.b	#IOF_QUICK,IO_Flags(a0)	;WaitIO() sees Request finished
	move.b	#NT_FREEMSG,LN_Type(a0)	;and AROS WaitIO() does not Remove() it

	moveq.l	#0,d0
	lea	IntName(pc),a1
	CALLEXEC OpenLibrary
	move.l	d0,IntBase(a4)
	moveq.l	#0,d0
	lea	GrafName(pc),a1
	CALLEXEC OpenLibrary
	move.l	d0,GrafBase(a4)
	moveq.l	#0,d4			;"OK"
oa_end:
	move.l	d4,d0
	movem.l	(sp)+,d4/a2
	rts

oa_err:
	bsr	CloseAll		;partial failure
	bra.s	oa_end

TimerName:
	dc.b	"timer.device",0
InputName:
	dc.b	"input.device",0
IntName:
	dc.b	"intuition.library",0
GrafName:
	dc.b	"graphics.library",0
FSRName:
	dc.b	"FileSystem.resource",0
	even

NodeName:
	dc.b	"fat95",0
IDStr:
	VERSION_STRING
	dc.b	0
	even

;--- ROM-Code init -----------------------------------------
; d0 <- 0
; a0 <- SegList
; a6 <- &ExecBase
;
; Register FAT\0..FAT\FAT_MAX_REG_VARIANT in FileSystem.resource so
; entries with any partition-selector DOS type match the ROM handler,
; then EXF\0..EXF\FAT_MAX_REG_VARIANT, each type with its $ff entry.
; d4 and d5 survive bsr to RegisterFS (not in its save list).

InitCode:
	movem.l	d4-d5,-(sp)
	move.l	#"FAT"<<8,d5		;FAT\<n> first, then EXF\<n>
ic_type:
	moveq.l	#0,d4			;variant counter (FAT\<d4>)
ic_loop:
	; "FAT" is read as three packed ASCII bytes (big-endian):
	;   'F'=$46, 'A'=$41, 'T'=$54  ->  $00464154
	; Shifting left 8 bits parks them in the top three bytes:
	;   "FAT"<<8  ->  $46415400  (DOS type FAT\0, low byte = selector)
	move.l	d5,d0
	or.b	d4,d0			;d0 = FAT\<d4> ($46415400 | d4)
	bsr	RegisterFS		;d0 -> SegList or 0
	addq.b	#1,d4
	cmp.b	#FAT_MAX_REG_VARIANT,d4
	bls.s	ic_loop
	move.l	d5,d0
	st	d0			;..plus one entry for the device-name scheme
	bsr	RegisterFS
	cmp.l	#"EXF"<<8,d5
	beq.s	ic_end

	move.l	#"EXF"<<8,d5
	bra.s	ic_type
ic_end:
	movem.l	(sp)+,d4-d5
	rts				;last call's SegList/0 is the Resident return

;--- resolve the partition selector ------------------------
; Decide which FAT partition this mount wants. Two equally-supported
; schemes; each mount picks its own by its DosType value:
;
;   DosType byte:  the selector is the low byte of the DosType
;                  (FAT\<n>), so a mount with DosType $4641540<n>
;                  picks partition index <n>-1. Device name is free-form.
;
;   Device name:   DosType is the canonical DEVICE_DOSTYPE_MARKER
;                  ($464154FF) or EXF\$ff and the partition is the trailing
;                  decimal number of the device name, the partition
;                  index: CF0: -> index 0, CF4: -> first MBR logical.
;                  (internally name+1, since selector 0 is whole disk).
;                  No number defaults to index 0; a number
;                  above 254 fails the mount.
;
; On unpartitioned media (floppy/raw FAT) the selector is ignored later
; by GetDiskParams, so both schemes mount the whole volume the same way.
;
; a4 <- globals base
; d0 -> 0 = ok (PartitionSelector set), nonzero = DOS error (fail mount)
SetPartSelector:
	movem.l	d2-d4,-(sp)
	cmp.b	#$ff,DosType+3(a4)	;FAT\$ff or EXF\$ff
	bne.w	sps_byte

	;device-name scheme: scan trailing decimal digits of the name
	move.l	DeviceNode(a4),a0
	move.l	DOL_Name(a0),d0
	lsl.l	#2,d0			;BPTR -> APTR
	move.l	d0,a0			;&BSTR (length byte first)
	moveq.l	#0,d1
	move.b	(a0)+,d1		;d1 = name length
;-- a register-time dedup suffix ".n" (name-clash uniquification) is not a
;   partition selector: strip a trailing dot-digits group before scanning,
;   or CF0.1 would select the second partition instead of the first
	moveq.l	#0,d4			;d4 = trailing digit count
	lea	(a0,d1.l),a1		;a1 = one past the last char
sps_sufscan:
	cmp.l	d1,d4
	bhs.s	sps_sufdone		;all digits -> no suffix
	move.b	-(a1),d0
	sub.b	#'0',d0
	bcs.s	sps_sufchk
	cmp.b	#9,d0
	bhi.s	sps_sufchk
	addq.l	#1,d4
	bra.s	sps_sufscan
sps_sufchk:
	tst.l	d4
	beq.s	sps_sufdone		;no digits at the end
	cmp.b	#'.',(a1)
	bne.s	sps_sufdone		;digits not preceded by a dot
	sub.l	d4,d1			;drop ".<digits>"
	subq.l	#1,d1
sps_sufdone:
	moveq.l	#0,d2			;accumulated trailing value
	moveq.l	#0,d3			;1 once a digit has been seen
sps_scan:
	tst.b	d1
	beq.s	sps_done
	moveq.l	#0,d0
	move.b	(a0)+,d0
	sub.b	#'0',d0
	bcs.s	sps_reset		;< '0' -> not a digit
	cmp.b	#9,d0
	bhi.s	sps_reset		;> '9' -> not a digit
	move.l	d2,d4			;value*10 = value*2 + value*8
	add.l	d2,d2
	lsl.l	#3,d4
	add.l	d4,d2
	add.l	d0,d2			;value = value*10 + digit
	cmp.l	#256,d2
	bcs.s	sps_keep
	move.l	#256,d2			;clamp so absurd names can't wrap
sps_keep:
	moveq.l	#1,d3
	bra.s	sps_next
sps_reset:
	moveq.l	#0,d2			;non-digit breaks the trailing run
	moveq.l	#0,d3
sps_next:
	subq.b	#1,d1
	bra.s	sps_scan
sps_done:
	tst.b	d3
	beq.s	sps_default		;no number -> first partition
	cmp.l	#254,d2			;0-based name 0..254 -> selector 1..255
	bhi.s	sps_range		;name >254 has no partition -> fail
	addq.l	#1,d2			;0-based device name -> 1-based selector
	move.b	d2,PartitionSelector(a4)
	moveq.l	#0,d0			;ok
	bra.s	sps_exit
sps_default:
	move.b	#1,PartitionSelector(a4)	;no number -> first partition
	moveq.l	#0,d0			;ok
	bra.s	sps_exit
sps_range:
	move.l	#218,d0			;ERROR_DEVICE_NOT_MOUNTED
	bra.s	sps_exit
sps_byte:
	move.b	DosType+3(a4),PartitionSelector(a4)
	moveq.l	#0,d0			;ok
sps_exit:
	movem.l	(sp)+,d2-d4
	tst.l	d0			;set flags for the caller
	rts

;--- register with filesystem.resource ---------------------
; An entry of an older fat95 version is pointed at this code, its old
; segment stays loaded for the volumes that still use it.
; d0 <- DosType
; a6 <- ExecBase
; d0 -> SegList or 0

RegisterFS:
	movem.l	d2-d3/a2-a3,-(sp)
	move.l	d0,d3			;DosType
	lea	FSRName(pc),a1
	jsr	OpenResource(a6)
	tst.l	d0
	beq.s	rfs_end

	move.l	d0,a2			;&FileSystemResource
	jsr	Forbid(a6)
	move.l	FSR_List(a2),d2
rfs_search:
	move.l	d2,a3			;&FileSystemEntry
	move.l	(a3),d2
	beq.s	rfs_new

	cmp.l	FSE_DosType(a3),d3
	bne.s	rfs_search

	cmp.l	#FILE_VERSION<<16+FILE_REVISION,FSE_Version(a3)
	bcc.s	rfs_have		;same version or newer: keep its code

	bsr	rfs_fill
	lea	IDStr+6(pc),a1
	move.l	a1,LN_Name(a3)
rfs_have:
	jsr	Permit(a6)
	tst.l	LN_Name(a3)
	bne.s	rfs_ok
rfs_name:
	; Skip the "$VER: " prefix (6 bytes) so the FileSysEntry's
	lea	IDStr+6(pc),a1
	move.l	a1,LN_Name(a3)
rfs_ok:
	move.l	FSE_SegList(a3),d0
rfs_end:
	movem.l	(sp)+,d2-d3/a2-a3
	rts

rfs_new:
	jsr	Permit(a6)
	moveq.l	#FSE_MySizeof,d0
	move.l	#MEMF_PUBLIC+MEMF_CLEAR,d1
	jsr	AllocMem(a6)
	tst.l	d0
	beq.s	rfs_end

	move.l	d0,a3			;new &FileSystemEntry
	move.l	d3,FSE_DosType(a3)
	bsr	rfs_fill
	jsr	Forbid(a6)
	lea	FSR_List(a2),a0
	move.l	a3,a1
	bsr	MyAddHead
	jsr	Permit(a6)
	bra.s	rfs_name

; version, flags, stack and this code into the entry at a3
rfs_fill:
	move.l	#FILE_VERSION<<16+FILE_REVISION,FSE_Version(a3)
	move.l	#$0190,FSE_PatchFlags(a3)
	move.l	#4096,FSE_StackSize(a3)
	lea	Start(pc),a0
	move.l	a0,d0
	subq.l	#4,d0
	lsr.l	#2,d0
	move.l	d0,FSE_SegList(a3)
	moveq.l	#-1,d0
	move.l	d0,FSE_GlobVec(a3)
	rts

;--- invert unicode tables ---------------------------------

InvertCodePage:
	move.l	CodePage(a4),d0
	beq.w	icp_oem

	moveq.l	#256/4-1,d1
icp_1:
	clr.l	-(sp)			;head
	dbf	d1,icp_1

	move.l	d0,a0
	moveq.l	#0,d0
	move.w	#256-1,d1
icp_2:
	move.b	(a0),d0
	addq.l	#2,a0
	move.b	#1,(sp,d0.l)		;mark used pages
	dbf	d1,icp_2

	move.l	sp,a0
	moveq.l	#1,d0
	move.w	#256-1,d1
icp_3:
	tst.b	(a0)
	beq.s	icp_4

	move.b	d0,(a0)			;assign page bufs
	addq.w	#1,d0
icp_4:
	addq.l	#1,a0
	dbf	d1,icp_3

	lsl.w	#8,d0
	move.l	d0,InvCodeLen(a4)
	moveq.l	#MEMF_NORM,d1
	CALLEXEC AllocMem		;main table
	move.l	d0,InvCodePage(a4)
	beq.s	icp_break

	move.l	sp,a0
	move.l	d0,a1
	moveq.l	#256/4-1,d1
icp_5:
	move.l	(a0)+,(a1)+		;copy head
	dbf	d1,icp_5

	move.l	InvCodeLen(a4),d1
	lsr.l	#2,d1
	moveq.l	#256/4,d0
	sub.l	d0,d1
	move.l	#"____",d0
icp_6:
	move.l	d0,(a1)+		;line defaults
	subq.w	#1,d1
	bgt.s	icp_6

	move.l	CodePage(a4),a0
	move.l	InvCodePage(a4),a1
	moveq.l	#0,d1
icp_7:
	moveq.l	#0,d0
	move.b	(a0)+,d0
	move.b	(a1,d0.l),d0
	lsl.w	#8,d0
	move.b	(a0)+,d0
	move.b	d1,(a1,d0.l)		;write chars
	addq.w	#1,d1
	cmp.w	#256,d1
	bcs.s	icp_7
icp_break:
	add.w	#256,sp
icp_oem:
	tst.l	OemPage(a4)
	beq.s	icp_end			;if requested..

	move.l	#OEM_INV+OEM_FWD,d0
	moveq.l	#MEMF_NORM,d1
	CALLEXEC AllocMem
	move.l	d0,InvOemPage(a4)	;..same thing again..
	bne.s	icp_ogot

	clr.l	OemPage(a4)		;no memory: names keep their chars
	bra.s	icp_end
icp_ogot:
	move.l	d0,a1
	moveq.l	#32-1,d0
	move.l	#$80818283,d1		;..for chars 128 ~ 255..
icp_ofill:
	move.l	d1,(a1)+		;..of standard names
	add.l	#$04040404,d1
	dbf	d0,icp_ofill

;-- forward table $a0..$ff behind it, $e0..$ff from the entry $20 below when the oem chunk lacks them
	move.l	OemPage(a4),a0
	move.l	a1,OemPage(a4)
	moveq.l	#64-1,d0
icp_ocopy:
	move.b	(a0)+,(a1)+
	dbf	d0,icp_ocopy

	cmp.l	#OEM_FWD,-64-4(a0)	;chunk size
	bcc.s	icp_ohigh

	lea	-32(a1),a0
icp_ohigh:
	moveq.l	#32-1,d0
icp_ocopy2:
	move.b	(a0)+,(a1)+
	dbf	d0,icp_ocopy2

	move.l	a1,a0			;from the top: the lowest char wins
	move.l	InvOemPage(a4),a1
	move.w	#$ff,d0
icp_oscan:
	moveq.l	#0,d1
	move.b	-(a0),d1
	bpl.s	icp_osnext

	and.b	#$7f,d1
	move.b	d0,(a1,d1.l)		;invert OEM char matrix
icp_osnext:
	subq.w	#1,d0
	cmp.w	#$a0,d0
	bcc.s	icp_oscan
icp_end:
	rts

;--- free inverse tabs -------------------------------------

FreeInvTables:
	move.l	InvCodePage(a4),d1
	beq.s	fit_1

	move.l	InvCodeLen(a4),d0
	move.l	d1,a1
	CALLEXEC FreeMem
fit_1:
	move.l	InvOemPage(a4),d1
	beq.s	fit_end

	move.l	#OEM_INV+OEM_FWD,d0
	move.l	d1,a1
	CALLEXEC FreeMem
fit_end:
	rts

;--- rename volume -----------------------------------------
; <- BPTR_BSTR Name;
; -> BOOL ok;

RD_MSDEBUF	= -XMSDE_Sizeof
RD_FROM		= RD_MSDEBUF-6
RD_TO		= RD_MSDEBUF-12
RD_NAME		= RD_MSDEBUF-24

RenameDisk:
	link.w	a5,#RD_NAME
	movem.l	d2-d3/a2,-(sp)

	moveq.l	#0,d0
	bsr	ReadSingle		;the boot block gets the name as well
	tst.l	d0
	beq.w	rd_error
	move.l	RootXLock(a4),a0
	tst.l	XL_Key(a0)
	beq.s	rd_check		;if present..

	move.b	XL_MSDE+MSDE_Flags(a0),d2
	clr.b	XL_MSDE+MSDE_Flags(a0)
	bsr	DeleteXLock		;..delete old disk name
	move.l	RootXLock(a4),a0
	tst.l	d0
	bne.s	rd_deleted
	move.b	d2,XL_MSDE+MSDE_Flags(a0)
	bra.w	rd_error
rd_deleted:
	clr.l	XL_Key(a0)
rd_check:
	move.l	8(a5),a0
	lea	RD_NAME(a5),a1
	cmp.w	#-2,FATType(a4)
	bne.s	rd_fatname
	bsr	BStr2ExLabel
	tst.l	d0
	bne	rd_xset
	bra.s	rd_ok
rd_fatname:
	bsr	BStr2DiskName
	tst.l	d0
	bne.s	rd_set			;new name valid
rd_ok:
	bsr	TouchBootBlock
	move.l	RootXLock(a4),a0
	move.l	SerialNum(a4),d0
	swap	d0
	move.l	d0,XL_MSDE+MSDE_CTime(a0)
	tst.l	XL_Key(a0)
	bne.s	rd_1

	pea	XL_MSDE(a0)
	bsr	GetDefVolName
	addq.l	#4,sp
	bra.s	rd_2
rd_1:
	add.w	#XL_MSDE,a0		;&MSDirEntry
	move.l	MSDE_Time(a0),d2	;save root date..
	move.l	MSDE_CTime(a0),d0
	move.l	d0,MSDE_Time(a0)	;put disk date here temporarily
	clr.l	MSDE_CTime(a0)
	clr.l	-(sp)
	move.l	a0,-(sp)
	bsr	WriteXMSDE
	addq.l	#8,sp
	move.l	RootXLock(a4),a0
	add.w	#XL_MSDE,a0		;&MSDirEntry
	move.l	MSDE_Time(a0),d0
	move.l	d0,MSDE_CTime(a0)
	move.l	d2,MSDE_Time(a0)	;..and restore
rd_2:
	bsr	TouchVolumeNode
	moveq.l	#TRUE,d0
rd_end:
	movem.l	(sp)+,d2-d3/a2
	unlk	a5
	rts

rd_error:
	moveq.l	#FALSE,d0
	bra.s	rd_end

rd_set:
	lea	RD_MSDEBUF(a5),a2	;optimize
	pea	RD_TO(a5)
	bsr	PackRootDir		;densify root dir
	move.l	RootCluster(a4),d0
	bsr	Cluster2Block
	move.l	d0,RD_FROM(a5)
	clr.w	RD_FROM+4(a5)
	move.l	a2,-(sp)
	pea	RD_FROM(a5)
	bsr	ReadXMSDE		;read first entry and..
	move.l	a2,-(sp)
	pea	RD_TO(a5)
	move.l	RootXLock(a4),-(sp)
	bsr	CheckDirSpace		;..if there is room,..
	add.w	#24,sp
	tst.l	RD_TO(a5)
	beq.s	rd_error

	pea	RD_TO(a5)
	move.l	a2,-(sp)
	bsr	MoveXMSDE		;..move it to end
	addq.l	#8,sp

	move.l	RootXLock(a4),a2
	move.l	RootCluster(a4),d0
	bsr	Cluster2Block
	move.l	d0,XL_Key(a2)
	clr.w	XL_Offset(a2)		;new first entry = disk name
	lea	RD_NAME(a5),a0
	lea	XL_MSDE(a2),a1		;&MSDirEntry of root
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+		;MSDE_Name...MSDE_Flags
	bra.w	rd_ok

;- - exFAT: the label is a volume label entry (type $83) - - - - - - - - - -

rd_xset:
	move.l	RootCluster(a4),d0
	bsr	Cluster2Block
	move.l	d0,d2
	moveq.l	#0,d3
rdx_loop:
	move.l	d2,d0
	bsr	ReadDirBlock
	tst.l	d0
	beq	rd_error
	move.l	d0,a2
	add.w	d3,a2
	moveq.l	#$7f,d0
	and.b	(a2),d0
	beq	rdx_find		;end of dir
	subq.b	#3,d0
	beq	rdx_put			;a label in use or not: a volume has one
	bsr	NextMSDE
	tst.l	d2
	bne	rdx_loop
rdx_find:
	pea	1.w
	move.l	RootXLock(a4),-(sp)
	bsr	ExFindSlots
	addq.l	#8,sp
	move.l	d0,d2
	beq	rd_error
	move.l	d1,d3			;position of the entry
	bsr	ReadDirBlock
	tst.l	d0
	beq	rd_error
	move.l	d0,a2
	add.w	d3,a2
rdx_put:
	move.l	a2,d0
	bsr	BlockChanged
	lea	RD_NAME(a5),a0
	move.l	a2,a1
	bsr	ExPutLabel
rdx_set:
	move.l	RootXLock(a4),a2
	move.l	d2,XL_Key(a2)
	move.w	d3,XL_Offset(a2)	;new label position
	lea	RD_NAME(a5),a0
	lea	XL_MSDE(a2),a1
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+		;MSDE_Name...MSDE_Flags
	bra	rd_ok

;--- exFAT volume label ------------------------------------
; a0 <- BPTR_BSTR Name, a1 <- 12 bytes to fill as BStr2DiskName() does,
; but with the case and the characters of the Amiga name;
; d0 -> BOOL (there is a name)

BStr2ExLabel:
	movem.l	d2/a2-a3,-(sp)
	move.l	a1,a2
	move.l	a0,d0
	beq	b2x_end
	lsl.l	#2,d0
	move.l	d0,a1			;&BSTR
	moveq.l	#0,d0
	move.b	(a1)+,d0
	beq	b2x_end
	move.w	d0,d1
	moveq.l	#11-1,d2
b2x_loop:
	moveq.l	#' ',d0			;space pad
	subq.w	#1,d1
	bmi	b2x_char
	move.b	(a1)+,d0
	cmp.b	#' ',d0
	bcs	b2x_bad			;control char
	lea	ebn_chars(pc),a3
b2x_scan:
	tst.b	(a3)
	beq	b2x_char
	cmp.b	(a3)+,d0
	bne	b2x_scan
b2x_bad:
	moveq.l	#'_',d0
b2x_char:
	move.b	d0,(a2)+
	dbf	d2,b2x_loop
	move.b	#$28,(a2)		;MSDE_Flags
	sub.w	#11,a2
	cmp.b	#$e5,(a2)
	bne	b2x_ok
	move.b	#$05,(a2)		;$e5 marks deleted entries
b2x_ok:
	moveq.l	#TRUE,d0
b2x_end:
	movem.l	(sp)+,d2/a2-a3
	rts

; a0 <- name as above, a1 <- directory entry to fill

ExPutLabel:
	movem.l	d2/a2/a6,-(sp)
	move.l	a1,a2
	moveq.l	#MSDE_Sizeof/4-1,d0
	moveq.l	#0,d1
xpl_clear:
	move.l	d1,(a2)+
	dbf	d0,xpl_clear
	moveq.l	#11,d2			;length without trailing blanks
xpl_trim:
	cmp.b	#' ',-1(a0,d2.w)
	bne	xpl_len
	subq.w	#1,d2
	bne	xpl_trim
xpl_len:
	move.b	#$83,(a1)+
	move.b	d2,(a1)+
	beq	xpl_end
	move.l	CodePage(a4),a6
	subq.w	#1,d2
	move.b	(a0)+,d1
	cmp.b	#$05,d1
	bne	xpl_char
	move.b	#$e5,d1
	bra	xpl_char
xpl_loop:
	moveq.l	#0,d1
	move.b	(a0)+,d1
xpl_char:
	move.l	a6,d0
	beq	xpl_plain
	add.w	d1,d1
	move.b	1(a6,d1.w),(a1)+	;low byte..
	move.b	(a6,d1.w),(a1)+		;..and high byte of the unit
	dbf	d2,xpl_loop
	bra	xpl_end
xpl_plain:
	move.b	d1,(a1)+
	clr.b	(a1)+
	dbf	d2,xpl_loop
xpl_end:
	movem.l	(sp)+,d2/a2/a6
	rts

;--- densify root dir --------------------------------------
; <- struct DiskKey *first free position;

PRD_MSDEBUF	= -XMSDE_Sizeof
PRD_FROM	= PRD_MSDEBUF-8

PackRootDir:
	link.w	a5,#PRD_FROM
	move.l	a2,-(sp)
	move.l	RootCluster(a4),d0
	bsr	Cluster2Block
	move.l	d0,PRD_FROM(a5)
	clr.w	PRD_FROM+4(a5)		;source..
	move.l	8(a5),a0
	move.l	d0,(a0)+
	clr.w	(a0)			;..= target = start of root dir
	lea	PRD_MSDEBUF(a5),a2	;optimize
prd_loop:
	tst.l	PRD_FROM(a5)
	beq.s	prd_end			;end of dir

	move.l	a2,-(sp)
	pea	PRD_FROM(a5)
	bsr	ReadXMSDE
	addq.w	#8,sp
	tst.w	d0
	beq.s	prd_error		;read error

	move.b	(a2),d0
	beq.s	prd_end			;unused entry, stop

	cmp.b	#MSDEB_DELETED,d0
	beq.s	prd_loop		;skip deleted entry

	move.l	8(a5),-(sp)
	move.l	a2,-(sp)
	bsr	MoveXMSDE
	addq.l	#8,sp
	bra.s	prd_loop
prd_end:
	move.l	(sp)+,a2
	unlk	a5
	rts

prd_error:
	moveq.l	#-1,d0
	bra.s	prd_end

;--- endian conversion Motorola <-> Intel ------------------

ReverseW	macro			;reverse word
		rol.w	#8,\1
		endm

ReverseL	macro			;reverse longword
		ifd	__68080__
		machine	68080
		perm	#@3210,\1,\1	;080: byte reverse in one instruction
		machine	68020
		else
		rol.w	#8,\1
		swap	\1
		rol.w	#8,\1
		endif
		endm

;--- read a little-endian word from possibly-unaligned memory ---
; ReadLE_W takes three parameters: a constant byte-offset, an address
; register holding the base, and a data register receiving the host-
; endian value. E.g. ReadLE_W 0,a0,d0
;
; On 68020+ the address can be unaligned, so the read is one move.w
; plus a ReverseW. On 68000 the read must be byte-by-byte; we
; shift-and-pack into the destination register and clear the upper
; bytes first so the macro doesn't depend on caller pre-clearing
; the register.

ReadLE_W	macro			;\3 = LE word at (\1)(\2), zero-extended
		moveq.l	#0,\3
		ifd	__68020__
		move.w	(\1)(\2),\3
		ReverseW \3
		else
		move.b	(1+\1)(\2),\3
		lsl.w	#8,\3
		move.b	(\1)(\2),\3
		endif
		endm

ReadLE_L	macro			;\3 = LE long at (\1)(\2), \4 = scratch
		ifd	__68020__
		move.l	(\1)(\2),\3
		ReverseL \3
		else
		ReadLE_W \1+2,\2,\3
		swap	\3
		ReadLE_W \1,\2,\4
		or.w	\4,\3
		endif
		endm

WriteLE_W	macro			;LE word at (\1)(\2) = \3.w, \3 destroyed
		move.b	\3,\1(\2)
		lsr.w	#8,\3
		move.b	\3,\1+1(\2)
		endm

WriteLE_L	macro			;LE long at (\1)(\2) = \3, \3 destroyed
		WriteLE_W \1,\2,\3
		swap	\3
		WriteLE_W \1+2,\2,\3
		endm

;--- copy a little-endian longword from (a1)+ to a host-endian
; longword field at \1(a4), using \2 as scratch on 68020+. On 68000
; we keep the original four-move.b sequence so the 68000 binary does
; not grow; on 68020+ we collapse to one move.l + ReverseL + move.l.

MoveLE32_BE	macro
		ifd	__68020__
		move.l	(a1)+,\2
		ReverseL \2
		move.l	\2,\1(a4)
		else
		move.b	(a1)+,(3+\1)(a4)
		move.b	(a1)+,(2+\1)(a4)
		move.b	(a1)+,(1+\1)(a4)
		move.b	(a1)+,\1(a4)
		endif
		endm


; a0 <- struct MSDirEntry *source;
; a1 <- struct MSDirEntry *target;

RCopyMSDE:
	move.l	(a0)+,(a1)+		;MSDE_Name through..
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
R2CopyMSDE:
	move.w	(a0)+,(a1)+		;..MSDE_CMilSecs
	moveq.l	#(MSDE_FSize-MSDE_CTime)/2-1,d1
rcm_loop:
	move.w	(a0)+,d0
	ReverseW d0
	move.w	d0,(a1)+		;reverse CTime through 1L words,..
	dbf	d1,rcm_loop

	move.l	(a0),d0
	ReverseL d0
	move.l	d0,(a1)			;..FSize longword
	rts

;--- first block of a dir ----------------------------------
; !attention! preserve a1
; a0 <- &XLock;
; d0 -> Block # or 0: an exFAT dir without clusters

DirBlock:
	moveq.l	#0,d0
	tst.w	FATType(a4)
	bpl.s	dbl_low

	move.w	XL_MSDE+MSDE_1H(a0),d0
	swap	d0
dbl_low:
	move.w	XL_MSDE+MSDE_1L(a0),d0
	tst.l	d0
	bne.s	Cluster2Block

	cmp.w	#-2,FATType(a4)
	bne.s	Cluster2Block		;0 = root dir
	tst.l	XL_Parent(a0)
	beq.s	Cluster2Block
	rts

;--- Cluster # -> Block # ----------------------------------
; !attention! preserve a1
; d0 <- Cluster #;
; d0 -> Block #;

Cluster2Block:
	subq.l	#2,d0			;data clusters start with # 2
	bcs.s	c2b_root
c2b_ok:
	move.w	ClusterShift(a4),d1
	lsl.l	d1,d0
	add.l	RootDirEnd(a4),d0
c2b_end:
	rts

c2b_root:
	move.l	RootCluster(a4),d0
	subq.l	#2,d0
	bcc.s	c2b_ok

	move.l	RootStartBlock(a4),d0	;Cluster 0 = root dir
	bra.s	c2b_end

;--- first cluster of an object ----------------------------
; a0 <- struct XLock *; d0 -> Cluster #, the high word only on FAT32

FirstCluster:
	moveq.l	#0,d0
	tst.w	FATType(a4)
	bpl.s	fcs_low
	move.w	XL_MSDE+MSDE_1H(a0),d0
	swap	d0
fcs_low:
	move.w	XL_MSDE+MSDE_1L(a0),d0
	rts

;--- Block # -> Cluster # ----------------------------------
; d0 <- Block #;
; d1 -> Cluster #;

Block2Cluster:
	sub.l	RootDirEnd(a4),d0
	bcs.s	b2c_error		;outside data area

	move.w	ClusterShift(a4),d1
	lsr.l	d1,d0
	addq.l	#2,d0
b2c_end:
	rts

b2c_error:
	moveq.l	#0,d0
	bra.s	b2c_end

; Cluster # outside of 2..LastCluster? \1 = Dn cluster, \2 = Dn scratch
BADCLUSTER	macro
	move.l	\1,\2
	subq.l	#1,\2
	beq	\3
	cmp.l	LastCluster(a4),\2
	bcc	\3
	endm

;--- follow block chain ------------------------------------
; d0 <- Block #;
; d0 -> next block # or 0

NextBlock:
	move.l	d2,-(sp)
	addq.l	#1,d0			;1 block further..
	move.l	RootDirEnd(a4),d2
	move.l	d0,d1
	sub.l	d2,d1
	bcs.s	nbl_end			;..is still inside root dir
	beq.s	nbl_stop		;..is end of root dir

	move.l	ClusterBlocks(a4),d2
	subq.l	#1,d2
	and.l	d1,d2
	beq.s	nbl_fat			;..is in next cluster

	cmp.l	TotalBlocks(a4),d0	;last Cluster is sometimes smaller (?)
	bcs.s	nbl_end			;..is in same cluster
nbl_fat:
	subq.l	#1,d1
	move.w	ClusterShift(a4),d2
	lsr.l	d2,d1
	addq.l	#2,d1			;old cluster #
	move.l	d1,d0
	bsr	NextCluster
	BADCLUSTER d0,d1,nbl_stop	;end of chain

	bsr	Cluster2Block
nbl_end:
	move.l	(sp)+,d2
	rts

nbl_stop:
	moveq.l	#0,d0
	bra.s	nbl_end

;*** format disk *******************************************
;--- set boot block serial ---------------------------------

TouchBootBlock:
	cmp.w	#-2,FATType(a4)
	bne	tbb_fat
	rts				;no serial or name to patch in an exFAT boot sector
tbb_fat:
	link.w	a5,#-DS_Sizeof
	move.l	a2,-(sp)
	moveq.l	#0,d0
	bsr	ReadSingle
	tst.l	d0
	beq.s	tbb_end

	move.l	d0,a2			;&block contents
	bsr	BlockChanged
	pea	-DS_Sizeof(a5)
	bsr	_DateStamp
	pea	-DS_Sizeof(a5)
	bsr	Date2MS
	addq.l	#8,sp
	move.l	d0,SerialNum(a4)	;MS_date << 16 + MS_time..
	lea	38(a2),a1
	tst.w	FATType(a4)
	bpl.s	tbb_1

	lea	66(a2),a1		;different position in FAT32
tbb_1:
	cmp.b	#$29,(a1)+		;older boot blocks..
	bne.s	tbb_end			;..are without this information

	move.b	d0,(a1)+
	move.b	SerialNum+2(a4),(a1)+
	move.b	SerialNum+1(a4),(a1)+
	move.b	SerialNum(a4),(a1)+	;..goes here
	move.l	RootXLock(a4),d0
	beq.s	tbb_end			;if known..

	move.l	d0,a0
	add.w	#XL_MSDE,a0
	tst.l	XMSDE_Key(a0)
	bne.s	tbb_2

	lea	tbb_default(pc),a0
tbb_2:
	moveq.l	#11-1,d0
tbb_nloop:
	move.b	(a0)+,(a1)+		;..update name as well
	dbf	d0,tbb_nloop
tbb_end:
	move.l	(sp)+,a2
	unlk	a5
	rts

tbb_default:
	dc.b	"NO NAME     "

;--- check formatting prerequisites ------------------------
; -> BOOL ok;

CheckInhibited:
	move.w	#202,d1			;"in use"
	tst.w	InhibitNest(a4)
	beq.s	chi_error		;too dangerous!!

	bsr	GetDiskParams		;set params
	move.w	#226,d1
	roxr.w	#1,d0
	bcc.s	chi_error		;no disk

	move.w	#214,d1
	roxr.w	#1,d0
	bcc.s	chi_error		;hard or..

	tst.w	SoftLocked(a4)
	bne.s	chi_error		;..soft write protection

	move.w	#225,d1
	roxr.w	#1,d0
	bcc.s	chi_error		;no Low-Level-Format

	moveq.l	#TRUE,d0		;"OK"
chi_end:
	rts

chi_error:
	move.w	d1,ErrorNum(a4)
	moveq.l	#FALSE,d0
	bra.s	chi_end

;--- logical formatting ------------------------------------
; <- BPTR_BSTR Name, LONG DosType;
; -> BOOL ok;

FMTCHUNK	= 128*1024		;zero buffer for the FAT and root dir

FormatDisk:
	link.w	a5,#-20			;-12: name, -16: zero buffer, -20: its blocks
	movem.l	d2-d4/a2,-(sp)

;- - prerequisites - - - - - - - - - - - - - - - - - - - - -

	bsr	CheckInhibited
	move.l	d0,d2
	beq.w	fmd_end

;- - name & date - - - - - - - - - - - - - - - - - - - - - -

	pea	-12(a5)
	bsr	_DateStamp
	pea	-12(a5)
	bsr	Date2MS
	addq.l	#8,sp
	move.l	d0,SerialNum(a4)	;MS_date << 16 + MS_time

	move.l	8(a5),a0
	lea	-12(a5),a1
	bsr	BStr2DiskName		;MSDE_Name[11] + MSDE_Flags

;- - Bootblock  - - - - - - - - - - - - - - - - - - - - - -

	moveq.l	#63,d2			;usually 63 or..
	move.w	BlocksPerTrack(a4),d0
	cmp.w	d0,d2
	bcc.s	fd_t4
fd_t1:
	move.l	FirstBlock(a4),d0
	move.l	d2,d1
	UDIVMOD32
	tst.l	d1
	bne.s	fd_t2

	move.l	FirstBlock(a4),d0
	add.l	TotalBlocks(a4),d0
	move.l	d2,d1
	UDIVMOD32
	tst.l	d1
	beq.s	fd_t3
fd_t2:
	move.l	d2,d0
	moveq.l	#32,d2			;..32 blocks/track
	cmp.l	d2,d0
	bgt.s	fd_t1

	moveq.l	#1,d2
fd_t3:
	move.w	d2,BlocksPerTrack(a4)
fd_t4:
	moveq.l	#MSDE_Sizeof,d0
	add.w	BlockSize(a4),d0
	move.l	BufMemType(a4),d1
	CALLEXEC AllocMem
	move.l	d0,a2
	tst.l	d0
	beq.w	fmd_nomem

	move.l	12(a5),d0
	clr.b	d0
	cmp.l	#"EXF"<<8,d0		;DosType EXF\<n> asks for exFAT,..
	beq	fmd_exfat
	cmp.w	#-2,FATType(a4)		;..and an exFAT volume stays one
	bne	fmd_notex
fmd_exfat:
	btst	#6,CmdFlags(a4)		;word bit 14 = "e" option
	bne	fmd_exon
	move.w	#236,ErrorNum(a4)	;exFAT is off: not implemented
	moveq.l	#FALSE,d0
	bra	fmd_exoff
fmd_exon:
	move.l	8(a5),a0
	lea	-12(a5),a1
	bsr	BStr2ExLabel
	pea	-12(a5)
	bsr	FormatExFat
	addq.l	#4,sp
fmd_exoff:
	move.l	d0,d2
	moveq.l	#MSDE_Sizeof,d0
	add.w	BlockSize(a4),d0
	move.l	a2,a1
	CALLEXEC FreeMem
	tst.l	d2
	bne	fmd_ok
	bra	fmd_close		;failed: d2 = FALSE
fmd_notex:
	lea	BootSample12(pc),a0
	move.w	FATType(a4),d4
	bpl.s	fmd_b1

	add.w	#BootSample32-BootSample12,a0
fmd_b1:
	move.l	a2,a1
	moveq.l	#512/8-1,d0
fmd_bcopy:
	move.l	(a0)+,(a1)+		;copy standard boot block
	move.l	(a0)+,(a1)+
	dbf	d0,fmd_bcopy

	lea	24(a2),a1		;update parameters
	move.b	BlocksPerTrack+1(a4),(a1)+
	move.b	BlocksPerTrack(a4),(a1)+
	move.b	Surfaces+1(a4),(a1)+
	move.b	Surfaces(a4),(a1)+
	move.b	HiddenBlocks+3(a4),(a1)+
	move.b	HiddenBlocks+2(a4),(a1)+
	move.b	HiddenBlocks+1(a4),(a1)+
	move.b	HiddenBlocks(a4),(a1)+
	lea	11(a2),a1
	move.b	BlockSize+1(a4),(a1)+
	move.b	BlockSize(a4),(a1)+
	move.b	BlocksPerCluster(a4),(a1)+
	move.b	FATStartBlock+1(a4),(a1)+
	move.b	FATStartBlock(a4),(a1)+
	move.b	NumFATCopies(a4),(a1)+
	tst.w	d4
	bmi.s	fmd_u1

	move.l	RootDirEnd(a4),d0
	sub.l	RootStartBlock(a4),d0
	move.w	BlockShift(a4),d1
	lsl.l	d1,d0
	lsr.l	#5,d0			;/= MSDE_Sizeof
	move.b	d0,(a1)+
	ror.w	#8,d0
	move.b	d0,(a1)+
	tst.w	TotalBlocks(a4)		;H-word only!!
	bne.s	fmd_u1

	move.b	TotalBlocks+3(a4),(a1)+
	move.b	TotalBlocks+2(a4),(a1)+	;is < 64K
	bra.s	fmd_u2
fmd_u1:
	lea	32(a2),a1
	move.b	TotalBlocks+3(a4),(a1)+
	move.b	TotalBlocks+2(a4),(a1)+
	move.b	TotalBlocks+1(a4),(a1)+
	move.b	TotalBlocks(a4),(a1)+	;is >= 64K
	tst.w	d4
	bpl.s	fmd_u2

	move.b	BlocksPerFAT+3(a4),(a1)+
	move.b	BlocksPerFAT+2(a4),(a1)+
	move.b	BlocksPerFAT+1(a4),(a1)+
	move.b	BlocksPerFAT(a4),(a1)+
	lea	67(a2),a1
	bra.s	fmd_u3
fmd_u2:
	lea	22(a2),a1
	move.b	BlocksPerFAT+3(a4),(a1)+
	move.b	BlocksPerFAT+2(a4),(a1)+
	lea	39(a2),a1
fmd_u3:
	move.b	SerialNum+3(a4),(a1)+	;Serial # and..
	move.b	SerialNum+2(a4),(a1)+
	move.b	SerialNum+1(a4),(a1)+
	move.b	SerialNum(a4),(a1)+
	lea	-12(a5),a0
	moveq.l	#11-1,d0
fmd_u4:
	move.b	(a0)+,(a1)+		;..Name
	dbf	d0,fmd_u4

	tst.w	d4
	ble.s	fmd_u5			;FAT12 sample boot block or..

	move.b	#$f8,21(a2)		;.. adapt media description..
	move.b	#'6',58(a2)		;..for "FAT16"
fmd_u5:
	moveq.l	#0,d0
	move.l	a2,a0
	bsr	_WBlock
	tst.w	d4
	bpl.w	fmd_fstart		;FAT32 only

	moveq.l	#6,d0
	move.l	a2,a0
	bsr	_WBlock			;FAT32: Boot block duplicate

;- - Extended boot block - - - - - - - - - - - - - - - - - -

	bsr	fmd_clrbuf
	move.l	#$000055aa,508(a2)	;signature only

	moveq.l	#2,d0
	move.l	a2,a0
	bsr	_WBlock			;ExtBootBlock and..
	moveq.l	#8,d0
	move.l	a2,a0
	bsr	_WBlock			;..dupl

;- - FileSysInfoBlock - - - - - - - - - - - - - - - - - - -

	bsr	fmd_clrbuf
	move.l	#"RRaA",(a2)
	lea	484(a2),a0
	move.l	#"rrAa",(a0)+
	moveq.l	#-1,d0
	move.l	d0,(a0)+
	move.b	#2,(a0)
	move.w	#$55aa,510(a2)
	moveq.l	#7,d0
	move.l	a2,a0
	bsr	_WBlock			;dupl
	moveq.l	#0,d0
	move.b	BlocksPerCluster(a4),d0
	LOG2
	move.l	TotalBlocks(a4),d1
	sub.l	RootDirEnd(a4),d1	;# free data blocks
	lsr.l	d0,d1
	subq.l	#1,d1			;use 1 root cluster
	ReverseL d1
	move.l	d1,488(a2)
	moveq.l	#1,d0
	move.l	a2,a0
	bsr	_WBlock			;the Info-Block itself

;- - unused head blocks  - - - - - - - - - - - - - - - - - -

	bsr	fmd_clrbuf
	moveq.l	#3,d2
	moveq.l	#3-1,d3
fmd_clr1:
	move.l	d2,d0
	move.l	a2,a0
	bsr	_WBlock			;blocks #3..5
	addq.l	#1,d2
	dbf	d3,fmd_clr1

	moveq.l	#9,d2
	move.w	FATStartBlock(a4),d3
	sub.w	d2,d3
fmd_clr2:
	move.l	d2,d0
	move.l	a2,a0
	bsr	_WBlock			;blocks #9..(usually) 31
	addq.l	#1,d2
	subq.w	#1,d3
	bgt.s	fmd_clr2

;- - FAT  - - - - - - - - - - - - - - - - - - - - - - - - -

fmd_fstart:
	bsr	fmd_clrbuf
	tst.w	FATType(a4)
	beq.s	fmd_f12
	bgt.s	fmd_f16

	move.l	#$f8ffff0f,(a2)
	move.l	#$ffffff0f,d0
	move.l	d0,4(a2)
	move.l	d0,8(a2)		;1 FAT32 root cluster
	bra.s	fmd_fdo
fmd_f16:
	move.l	#$f8ffffff,(a2)
	bra.s	fmd_fdo
fmd_f12:
	move.l	#$f9ffff00,(a2)
fmd_fdo:
	move.l	RootDirEnd(a4),d0	;no zero run is longer than the area before the data
	bsr	fmd_zalloc
	moveq.l	#0,d2
	move.w	FATStartBlock(a4),d2
	move.b	NumFATCopies(a4),d4
fmd_fat:
	move.l	d2,d0
	move.l	a2,a0
	bsr	_WBlock			;first block: the reserved entries..
	addq.l	#1,d2
	move.l	BlocksPerFAT(a4),d3
	subq.l	#1,d3
	bsr	fmd_zero		;..then zeros, many blocks per request
	subq.b	#1,d4
	bgt.s	fmd_fat

;- - root dir  - - - - - - - - - - - - - - - - - - - - - - -

	lea	-12(a5),a0
	move.l	a2,a1
	move.l	(a0)+,(a1)+		;make Name entry..
	move.l	(a0)+,(a1)+
	move.l	(a0),(a1)
	move.l	SerialNum(a4),d0
	ReverseL d0
	move.l	d0,MSDE_Time(a2)	;..and date it
	move.l	RootDirEnd(a4),d3
	sub.l	d2,d3
	bne.s	fmd_rstart

	move.b	BlocksPerCluster(a4),d3
fmd_rstart:
	move.l	d2,d0
	move.l	a2,a0
	bsr	_WBlock			;first block: the volume name..
	addq.l	#1,d2
	subq.l	#1,d3
	bsr	fmd_zero		;..then zeros
	bsr	fmd_zfree

	moveq.l	#MSDE_Sizeof,d0
	add.w	BlockSize(a4),d0
	move.l	a2,a1
	CALLEXEC FreeMem

fmd_ok:
	moveq.l	#TRUE,d2
fmd_close:
	bsr	CacheFlush		;write buffers
	bsr	DiskUpdate
	and.w	#$fff1,NewFlags(a4)	;just motor still running
fmd_end:
	bsr	CacheFree
	move.l	d2,d0
	movem.l	(sp)+,d2-d4/a2
	unlk	a5
	rts

fmd_nomem:
	move.w	#103,ErrorNum(a4)
	moveq.l	#FALSE,d2
	bra.s	fmd_close

;--- zero buffer for FormatDisk and FormatExFat: -16(a5) and its size in
;    blocks at -20(a5), both 0 when there is no memory for it (fmd_zero then
;    goes block by block).
; d0 <- blocks no zero run exceeds; FMTCHUNK at most, so less on a floppy.

fmd_zalloc:
	clr.l	-20(a5)
	move.l	d0,-(sp)
	move.l	#FMTCHUNK,d0
	move.w	BlockShift(a4),d1
	lsr.l	d1,d0
	cmp.l	(sp),d0
	bls.s	fmd_za1

	move.l	(sp),d0
fmd_za1:
	move.l	d0,(sp)
	lsl.l	d1,d0
	move.l	BufMemType(a4),d1
	or.l	#MEMF_CLEAR,d1
	CALLEXEC AllocMem
	move.l	d0,-16(a5)
	move.l	(sp)+,d1
	tst.l	d0
	beq.s	fmd_zaend

	move.l	d1,-20(a5)
fmd_zaend:
	rts

fmd_zfree:
	move.l	-16(a5),d0
	beq.s	fmd_zfend

	move.l	d0,a1
	move.l	-20(a5),d0
	move.w	BlockShift(a4),d1
	lsl.l	d1,d0
	CALLEXEC FreeMem
	clr.l	-16(a5)
	clr.l	-20(a5)
fmd_zfend:
	rts

;--- write zero blocks for FormatDisk
; d2 <- first relative block #, d2 -> the block after them
; d3 <- block count (0 or less: nothing to do); d3 -> 0
; a2 <- format buffer: MSDE_Sizeof bytes and a block, zero from MSDE_Sizeof on
; Each request takes up to FMTCHUNK bytes (the device's MaxTransfer is honoured
; in _Write). A loop with a variable step, not a counted one: it waits on
; device I/O, so its own cost does not matter.

fmd_zero:
	tst.l	d3
	ble.s	fmd_zend

	move.l	-20(a5),d1
	beq.s	fmd_zone		;no zero buffer: one block at a time

	cmp.l	d3,d1
	bls.s	fmd_z1

	move.l	d3,d1
fmd_z1:
	sub.l	d1,d3
	move.l	d1,-(sp)
	move.l	d2,d0
	add.l	FirstBlock(a4),d0
	move.l	-16(a5),a0
	bsr	_Write
	add.l	(sp)+,d2
	bra.s	fmd_zero
fmd_zone:
	move.l	d2,d0
	lea	MSDE_Sizeof(a2),a0	;a zero block
	bsr	_WBlock
	addq.l	#1,d2
	subq.l	#1,d3
	bra.s	fmd_zero
fmd_zend:
	moveq.l	#0,d3
	rts

fmd_clrbuf:
	moveq.l	#MSDE_Sizeof,d0
	add.w	BlockSize(a4),d0
	moveq.l	#0,d1
	move.l	a2,a0
fmd_cloop:
	move.l	d1,(a0)+
	move.l	d1,(a0)+
	subq.l	#8,d0
	bgt.s	fmd_cloop

	rts

	cnop	0,4

;--- boot sector samples for FormatDisk ---------------------

BootSample12:				;FAT12 and FAT16
	dc.b	$EB,$3C,$90		;branch to boot routine (i80x86-Code)
	dc.b	"FAT95   "		;System ID
	dc.b	$00,$02			;bytes/sector (little endian)
	dc.b	$02			;sectors/cluster
	dc.b	$01,$00			;# reserved sectors
	dc.b	$02			;# FAT copies
	dc.b	$70,$00			;# root dir entries
	dc.b	$00,$00			;# sectors (if < 65535)
	dc.b	$F9			;media ID
	dc.b	$03,$00			;sectors/FAT
	dc.b	$09,$00			;sectors/track
	dc.b	$02,$00			;# surfaces
	dc.b	$00,$00,$00,$00		;# hidden sectors
	dc.b	$00,$00,$00,$00		;# sectors (if >= 65535)
	dc.b	$00,$00			;drive #
	dc.b	$29			;"the next 3 fields are valid"
	dc.b	$6D,$29,$F4,$0F		;serial #
	dc.b	"           "		;volume name duplicate
	dc.b	"FAT12   "		;file system ID
	dc.b	$FA		;cli
	dc.b	$31,$C0		;xor ax,ax
	dc.b	$8E,$D0		;mov ss,ax
	dc.b	$BC,$00,$7C	;mov sp,0x7c00
	dc.b	$FB		;sti
	dc.b	$0E		;push cs
	dc.b	$1F		;pop ds
	dc.b	$E8,$00,$00	;call 0xe
	dc.b	$5E		;pop si
	dc.b	$83,$C6,$18	;add si,0x18
	dc.b	$AC		;lodsb
	dc.b	$84,$C0		;test al,al
	dc.b	$74,$09		;jz 0x20
	dc.b	$B4,$0E		;mov ah,0xe
	dc.b	$BB,$07,$00	;mov bx,0x7
	dc.b	$CD,$10		;int 0x10
	dc.b	$EB,$F2		;jmp 0x12
	dc.b	$31,$C0		;xor ax,ax
	dc.b	$CD,$16		;int 0x16
	dc.b	$CD,$19		;int 0x19
	dc.b	"Not a bootable disk",$0D,$0A
	dc.b	"Press a key to reboot",$0D,$0A
	dc.b	0
	dcb.b	510-(*-BootSample12),0	;unused
	dc.b	$55,$AA		;"magic number"

BootSample32:				;FAT32
	dc.b	$EB,$58,$90		;branch to boot routine (i80x86-Code)
	dc.b	"FAT95   "		;System ID
	dc.b	$00,$02			;bytes/sector (little endian)
	dc.b	$08			;sectors/cluster
	dc.b	$20,$00			;# reserved sectors (32)
	dc.b	$02			;# FAT copies
	dc.b	$00,$00			;# root dir entries (0)
	dc.b	$00,$00			;# sectors if < 65535 (0)
	dc.b	$F8			;media ID
	dc.b	$00,$00			;sectors/FAT (0)
	dc.b	$3F,$00			;sectors/track
	dc.b	$FF,$00			;# surfaces
	dc.b	$BD,$04,$7D,$00		;# hidden sectors
	dc.b	$86,$BB,$7E,$00		;# sectors
	dc.b	$A7,$1F,$00,$00		;sectors/FAT
	dc.b	$00,$00			;FAT flags
	dc.b	$00,$00			;Version #
	dc.b	$02,$00,$00,$00		;root cluster # (2)
	dc.b	$01,$00			;Block # FSInfo (1)
	dc.b	$06,$00			;Block # of boot block duplicate (6)
	dc.b	$00,$00,$00,$00
	dc.b	$00,$00,$00,$00
	dc.b	$00,$00,$00,$00		;12 reserved bytes
	dc.b	$80,$00			;drive #
	dc.b	$29			;"the next 3 fields are valid"
	dc.b	$F2,$18,$35,$14		;serial #
	dc.b	"           "		;volume name duplicate
	dc.b	"FAT32   "		;file system ID
	dc.b	$FA		;cli
	dc.b	$31,$C0		;xor ax,ax
	dc.b	$8E,$D0		;mov ss,ax
	dc.b	$BC,$00,$7C	;mov sp,0x7c00
	dc.b	$FB		;sti
	dc.b	$0E		;push cs
	dc.b	$1F		;pop ds
	dc.b	$E8,$00,$00	;call 0xe
	dc.b	$5E		;pop si
	dc.b	$83,$C6,$18	;add si,0x18
	dc.b	$AC		;lodsb
	dc.b	$84,$C0		;test al,al
	dc.b	$74,$09		;jz 0x20
	dc.b	$B4,$0E		;mov ah,0xe
	dc.b	$BB,$07,$00	;mov bx,0x7
	dc.b	$CD,$10		;int 0x10
	dc.b	$EB,$F2		;jmp 0x12
	dc.b	$31,$C0		;xor ax,ax
	dc.b	$CD,$16		;int 0x16
	dc.b	$CD,$19		;int 0x19
	dc.b	"Not a bootable disk",$0D,$0A
	dc.b	"Press a key to reboot",$0D,$0A
	dc.b	0
	dcb.b	510-(*-BootSample32),0	;unused
	dc.b	$55,$AA		;"magic number"
	cnop	0,4

;--- format a volume as exFAT ------------------------------
; Layout: boot regions (24 blocks), one FAT, the cluster heap with the
; allocation bitmap, the up-case table and the root dir at its start.
; The up-case table is generated from UpperRules.
; <- a2 = scratch buffer (BlockSize + 32 bytes), 4(sp) = &name entry
;    (11 characters + MSDE_Flags);
; -> d0 = BOOL

FX_CB		= -4			;blocks per cluster
FX_CSH		= -8			;log2 of FX_CB
FX_FATOFF	= -12
FX_ZBUF		= -16			;zero buffer, as in FormatDisk
FX_ZBLOCKS	= -20			;blocks in FX_ZBUF
FX_CLUSTERS	= -24
FX_BMBYTES	= -28
FX_BMCL		= -32			;clusters of the bitmap
FX_UPLEN	= -36
FX_UPSUM	= -40
FX_UPCL		= -44
FX_UPBUF	= -48
FX_FATLEN	= -52
FX_SUM		= -56			;boot region checksum
FX_HEAP		= -60

FormatExFat:
	link.w	a5,#-60
	movem.l	d2-d7/a3,-(sp)
	clr.l	FX_UPBUF(a5)
	clr.l	FX_ZBUF(a5)

;- - layout - - - - - - - - - - - - - - - - - - - - - - - -

	cmp.l	#4096,TotalBlocks(a4)
	bcs	fx_small
	move.l	TotalBlocks(a4),d0
	moveq.l	#20,d3
	sub.w	BlockShift(a4),d3
	lsr.l	d3,d0			;MByte
	move.l	#4096,d2		;cluster size in bytes
	cmp.l	#256,d0
	bls	fx_cs
	move.l	#32768,d2
	cmp.l	#32768,d0
	bls	fx_cs
	move.l	#131072,d2
fx_cs:
	move.w	BlockShift(a4),d1
	lsr.l	d1,d2
	move.l	d2,FX_CB(a5)		;blocks per cluster
	move.l	d2,d0
	LOG2
	move.l	d0,FX_CSH(a5)
	move.l	#2048,d3		;FAT offset: 2048 blocks or less
	cmp.l	#65536,TotalBlocks(a4)
	bcc	fx_fo
	move.l	#128,d3
fx_fo:
	move.l	d3,FX_FATOFF(a5)
	move.l	TotalBlocks(a4),d0
	sub.l	d3,d0
	move.l	d0,d1
	move.l	FX_CSH(a5),d2
	lsr.l	d2,d1			;upper limit of the cluster count
	addq.l	#2,d1
	lsl.l	#2,d1
	add.l	BlockMask(a4),d1
	move.w	BlockShift(a4),d2
	lsr.l	d2,d1			;FAT length
	move.l	d1,FX_FATLEN(a5)
	add.l	d3,d1
	move.l	FX_CB(a5),d0
	subq.l	#1,d0
	add.l	d0,d1
	not.l	d0
	and.l	d0,d1			;cluster heap, aligned to the cluster size
	move.l	d1,FX_HEAP(a5)
	move.l	TotalBlocks(a4),d0
	sub.l	d1,d0
	bls	fx_small
	move.l	FX_CSH(a5),d2
	lsr.l	d2,d0
	move.l	d0,FX_CLUSTERS(a5)
	cmp.l	#16,d0
	bcs	fx_small
	addq.l	#7,d0
	lsr.l	#3,d0
	move.l	d0,FX_BMBYTES(a5)	;bitmap bytes
	move.w	BlockShift(a4),d1
	add.w	FX_CSH+2(a5),d1		;log2 of the cluster size
	move.l	#1,d2
	lsl.l	d1,d2
	subq.l	#1,d2
	add.l	d2,d0
	lsr.l	d1,d0
	move.l	d0,FX_BMCL(a5)

;- - buffers: up-case table and zeros - - - - - - - - - - -

	move.l	#8192,d0
	move.l	BufMemType(a4),d1
	CALLEXEC AllocMem
	move.l	d0,FX_UPBUF(a5)
	beq	fx_nomem
	moveq.l	#-1,d0			;2 MBytes and more: the full buffer
	bsr	fmd_zalloc

;- - generate the up-case table - - - - - - - - - - - - - -

	move.l	FX_UPBUF(a5),a3
	lea	UpperRules(pc),a0
	moveq.l	#0,d3			;next unit to describe
fx_gen:
	moveq.l	#0,d4
	move.w	(a0)+,d4
	cmp.w	#$ffff,d4
	beq	fx_gdone
	moveq.l	#0,d5
	move.w	(a0)+,d5
	move.w	(a0)+,d6
	move.w	(a0)+,d7
	move.l	d4,d0
	sub.l	d3,d0
	beq	fx_nogap
	move.w	#$ffff,(a3)+		;identity run: $ffff, count
	ror.w	#8,d0
	move.w	d0,(a3)+
fx_nogap:
fx_unit:
	move.w	d4,d0
	tst.w	d6
	beq	fx_delta
	cmp.w	#3,d6
	beq	fx_single
	move.w	d4,d1
	and.w	#1,d1			;mode 1: odd units, mode 2: even units
	cmp.w	#2,d6
	bne	fx_par
	eor.w	#1,d1
fx_par:
	tst.w	d1
	beq	fx_emit
	subq.w	#1,d0
	bra	fx_emit
fx_single:
	move.w	d7,d0
	bra	fx_emit
fx_delta:
	add.w	d7,d0
fx_emit:
	ror.w	#8,d0
	move.w	d0,(a3)+
	addq.w	#1,d4
	cmp.w	d5,d4
	bls	fx_unit
	move.l	d5,d3
	addq.l	#1,d3
	bra	fx_gen
fx_gdone:
	move.l	#$10000,d0
	sub.l	d3,d0
	beq	fx_gend
	move.w	#$ffff,(a3)+		;identity run up to the last unit
	ror.w	#8,d0
	move.w	d0,(a3)+
fx_gend:
	move.l	a3,d0
	sub.l	FX_UPBUF(a5),d0
	move.l	d0,FX_UPLEN(a5)
	move.l	FX_UPBUF(a5),a1
	moveq.l	#0,d2			;checksum
	moveq.l	#0,d1
	move.l	d0,d3
	subq.l	#1,d3
fx_usum:
	move.b	(a1)+,d1
	ror.l	#1,d2
	add.l	d1,d2
	subq.l	#1,d3
	bpl	fx_usum
	move.l	d2,FX_UPSUM(a5)
	move.l	FX_UPLEN(a5),d0
	move.w	BlockShift(a4),d1
	add.w	FX_CSH+2(a5),d1
	moveq.l	#1,d2
	lsl.l	d1,d2
	subq.l	#1,d2
	add.l	d2,d0
	lsr.l	d1,d0
	move.l	d0,FX_UPCL(a5)

;- - FAT - - - - - - - - - - - - - - - - - - - - - - - - - -

	move.l	FX_FATOFF(a5),d0
	move.l	FX_FATLEN(a5),d1
	bsr	fx_zero
	move.l	a2,a0
	bsr	fx_clrbuf
	move.l	#$f8ffffff,d0
	move.l	d0,(a2)			;FAT[0]: media descriptor
	moveq.l	#-1,d0
	move.l	d0,4(a2)		;FAT[1]
	lea	8(a2),a0		;FAT[2..]: chains of the three files
	moveq.l	#2,d2			;cluster of the entry
	move.l	FX_BMCL(a5),d4
	bsr	fx_chain
	move.l	FX_UPCL(a5),d4
	bsr	fx_chain
	moveq.l	#1,d4			;the root dir
	bsr	fx_chain
	move.l	FX_FATOFF(a5),d0
	move.l	a2,a0
	bsr	_WBlock

;- - allocation bitmap - - - - - - - - - - - - - - - - - - -

	move.l	FX_HEAP(a5),d0
	move.l	FX_BMCL(a5),d1
	move.w	FX_CSH+2(a5),d2
	lsl.l	d2,d1
	bsr	fx_zero
	bsr	fx_clrbuf
	move.l	FX_BMCL(a5),d0
	add.l	FX_UPCL(a5),d0
	addq.l	#1,d0			;clusters in use
	move.l	a2,a0
fx_bits:
	move.l	d0,d1
	cmp.w	#8,d1
	bcs	fx_blast
	move.b	#$ff,(a0)+
	subq.l	#8,d0
	bra	fx_bits
fx_blast:
	moveq.l	#1,d2
	lsl.b	d1,d2
	subq.b	#1,d2
	move.b	d2,(a0)
	move.l	FX_HEAP(a5),d0
	move.l	a2,a0
	bsr	_WBlock

;- - up-case table - - - - - - - - - - - - - - - - - - - - -

	move.l	FX_UPCL(a5),d1
	move.w	FX_CSH+2(a5),d2
	lsl.l	d2,d1			;blocks of the table
	move.l	FX_BMCL(a5),d0
	move.w	FX_CSH+2(a5),d2
	lsl.l	d2,d0
	add.l	FX_HEAP(a5),d0		;first block of the table
	move.l	d0,d6
	bsr	fx_zero
	move.l	FX_UPLEN(a5),d3
	move.l	FX_UPBUF(a5),a3
fx_up:
	tst.l	d3
	ble	fx_updone
	bsr	fx_clrbuf
	move.l	a2,a0
	moveq.l	#0,d1
	move.w	BlockSize(a4),d1
	cmp.l	d3,d1
	bls	fx_upn
	move.l	d3,d1
fx_upn:
	sub.l	d1,d3
	subq.l	#1,d1
fx_upc:
	move.b	(a3)+,(a0)+
	dbf	d1,fx_upc
	move.l	d6,d0
	move.l	a2,a0
	bsr	_WBlock
	addq.l	#1,d6
	bra	fx_up
fx_updone:

;- - root dir - - - - - - - - - - - - - - - - - - - - - - -

	move.l	FX_BMCL(a5),d0
	add.l	FX_UPCL(a5),d0
	move.w	FX_CSH+2(a5),d2
	lsl.l	d2,d0
	add.l	FX_HEAP(a5),d0		;first block of the root dir
	move.l	d0,d6
	move.l	FX_CB(a5),d1
	bsr	fx_zero
	bsr	fx_clrbuf
	move.l	a2,a1
	move.l	8(a5),a0		;&name entry
	cmp.b	#' ',(a0)
	beq	fx_rootent		;no name
	bsr	ExPutLabel
	lea	32(a2),a1
fx_rootent:
	move.b	#$81,(a1)		;allocation bitmap
	moveq.l	#2,d0
	WriteLE_L 20,a1,d0
	move.l	FX_BMBYTES(a5),d0
	WriteLE_L 24,a1,d0
	lea	32(a1),a1
	move.b	#$82,(a1)		;up-case table
	move.l	FX_UPSUM(a5),d0
	WriteLE_L 4,a1,d0
	move.l	FX_BMCL(a5),d0
	addq.l	#2,d0
	WriteLE_L 20,a1,d0
	move.l	FX_UPLEN(a5),d0
	WriteLE_L 24,a1,d0
	move.l	d6,d0
	move.l	a2,a0
	bsr	_WBlock

;- - boot regions - - - - - - - - - - - - - - - - - - - - -

	moveq.l	#0,d7			;boot checksum
	moveq.l	#0,d2			;block in the region
fx_boot:
	bsr	fx_clrbuf
	cmp.w	#11,d2
	beq	fx_bdone		;block 11 holds the checksum
	tst.w	d2
	bne	fx_bext
	bsr	fx_bootsector
	bra	fx_bsum
fx_bext:
	cmp.w	#8,d2
	bhi	fx_bsum			;blocks 9 and 10: OEM parameters, reserved
	move.w	BlockSize(a4),d0
	move.b	#$55,-2(a2,d0.w)	;extended boot signature $aa550000
	move.b	#$aa,-1(a2,d0.w)
fx_bsum:
	bsr	fx_bootsum
	bra	fx_bwrite
fx_bdone:
	move.l	d7,d3			;block 11: the checksum, repeated
	move.l	a2,a1
	moveq.l	#0,d4
	move.w	BlockSize(a4),d4
	lsr.w	#2,d4
	subq.w	#1,d4
fx_bcs:
	move.l	d3,d0
	WriteLE_L 0,a1,d0
	addq.l	#4,a1
	dbf	d4,fx_bcs
fx_bwrite:
	move.l	d2,d0
	move.l	a2,a0
	bsr	_WBlock			;main boot region..
	move.l	d2,d0
	add.l	#12,d0
	move.l	a2,a0
	bsr	_WBlock			;..and its backup
	addq.w	#1,d2
	cmp.w	#12,d2
	bcs	fx_boot

	moveq.l	#TRUE,d0
fx_end:
	move.l	d0,d2
	move.l	FX_UPBUF(a5),d0
	beq	fx_nofree1
	move.l	d0,a1
	move.l	#8192,d0
	CALLEXEC FreeMem
fx_nofree1:
	bsr	fmd_zfree
	move.l	d2,d0
	movem.l	(sp)+,d2-d7/a3
	unlk	a5
	rts

fx_small:
	move.w	#221,ErrorNum(a4)	;volume too small
	bra	fx_fail
fx_nomem:
	move.w	#103,ErrorNum(a4)
fx_fail:
	moveq.l	#FALSE,d0
	bra	fx_end

; FAT entries for a file of d4 clusters starting at cluster d2,
; a0 -> entry, advances both

fx_chain:
	subq.l	#1,d4
	bmi	fx_cend
fx_clink:
	tst.l	d4
	beq	fx_clast
	move.l	d2,d0
	addq.l	#1,d0			;next cluster
	bra	fx_cput
fx_clast:
	moveq.l	#-1,d0
fx_cput:
	WriteLE_L 0,a0,d0
	addq.l	#4,a0
	addq.l	#1,d2
	subq.l	#1,d4
	bpl	fx_clink
fx_cend:
	rts

; clear the scratch block

fx_clrbuf:
	move.l	a2,a0
	move.w	BlockSize(a4),d1
	moveq.l	#0,d0
fx_cb1:
	move.l	d0,(a0)+
	subq.w	#4,d1
	bgt	fx_cb1
	rts

; write d1 blocks of zeros from block d0 (relative to the partition)

fx_zero:
	movem.l	d2-d3,-(sp)
	move.l	d0,d2
	move.l	d1,d3
	tst.l	FX_ZBLOCKS(a5)
	bne	fx_z1

	bsr	fmd_clrbuf		;no zero buffer: fmd_zero writes the block in a2
fx_z1:
	bsr	fmd_zero
	movem.l	(sp)+,d2-d3
	rts

; boot sector in the scratch block

fx_bootsector:
	move.b	#$eb,(a2)
	move.b	#$76,1(a2)
	move.b	#$90,2(a2)
	lea	fx_oem(pc),a0
	lea	3(a2),a1
	moveq.l	#8-1,d0
fx_bs1:
	move.b	(a0)+,(a1)+
	dbf	d0,fx_bs1
	move.l	FirstBlock(a4),d0
	WriteLE_L 64,a2,d0		;PartitionOffset
	move.l	TotalBlocks(a4),d0
	WriteLE_L 72,a2,d0		;VolumeLength
	move.l	FX_FATOFF(a5),d0
	WriteLE_L 80,a2,d0
	move.l	FX_FATLEN(a5),d0
	WriteLE_L 84,a2,d0
	move.l	FX_HEAP(a5),d0
	WriteLE_L 88,a2,d0
	move.l	FX_CLUSTERS(a5),d0
	WriteLE_L 92,a2,d0
	move.l	FX_BMCL(a5),d0
	add.l	FX_UPCL(a5),d0
	addq.l	#2,d0			;the root dir is behind bitmap and table
	WriteLE_L 96,a2,d0
	move.l	SerialNum(a4),d0
	WriteLE_L 100,a2,d0
	move.b	#$00,104(a2)
	move.b	#$01,105(a2)		;revision 1.00
	move.w	BlockShift(a4),d0
	move.b	d0,108(a2)
	move.w	FX_CSH+2(a5),d0
	move.b	d0,109(a2)
	move.b	#1,110(a2)		;1 FAT
	move.b	#$80,111(a2)
	lea	BootSample32+$5a(pc),a0
	lea	120(a2),a1
	move.w	#390-1,d0
fx_bs2:
	move.b	(a0)+,(a1)+
	dbf	d0,fx_bs2
	move.b	#$55,510(a2)
	move.b	#$aa,511(a2)
	move.w	BlockSize(a4),d0
	move.b	#$55,-2(a2,d0.w)
	move.b	#$aa,-1(a2,d0.w)
	rts

; add the scratch block to the boot checksum d7; the volume flags and
; the percentage in the boot sector do not count

fx_bootsum:
	move.l	a2,a0
	moveq.l	#0,d4
	move.w	BlockSize(a4),d4
	subq.w	#1,d4
	moveq.l	#0,d3
	moveq.l	#0,d1
fx_sum:
	move.b	(a0)+,d1
	tst.w	d2
	bne	fx_sadd
	cmp.w	#106,d3
	beq	fx_snext
	cmp.w	#107,d3
	beq	fx_snext
	cmp.w	#112,d3
	beq	fx_snext
fx_sadd:
	ror.l	#1,d7
	add.l	d1,d7
fx_snext:
	addq.w	#1,d3
	dbf	d4,fx_sum
	rts

fx_oem:
	dc.b	"EXFAT   "

;--- update disk date --------------------------------------
; -> BOOL ok;

SDI_KEY		= -8
SDI_MSDEBUF	= -8-XMSDE_Sizeof

SerializeDisk:
	link.w	a5,#SDI_MSDEBUF
	movem.l	d2/a2,-(sp)
	bsr	CheckInhibited
	move.l	d0,d2
	beq	sdi_end

	moveq.l	#FALSE,d2
	move.l	DosType(a4),d0
	cmp.l	DiskType(a4),d0
	bne	sdi_ndos

	bsr	TouchBootBlock		;set serial
	move.l	RootCluster(a4),d0
	bsr	Cluster2Block
	move.l	d0,SDI_KEY(a5)
	clr.w	SDI_KEY+4(a5)		;start of root dir
	lea	SDI_MSDEBUF(a5),a2	;&MSDEBuffer
sdi_loop:
	move.l	a2,-(sp)
	pea	SDI_KEY(a5)
	bsr	ReadXMSDE
	addq.l	#8,sp
	tst.w	d0
	beq	sdi_update		;end of root dir,..

	move.b	(a2),d0
	beq	sdi_update		;..no Disk name

	cmp.b	#MSDEB_DELETED,d0
	beq	sdi_loop		;skip deleted and..

	btst	#3,MSDE_Flags(a2)
	beq	sdi_loop		;..normal entries

	move.l	SerialNum(a4),d0	;put new date/time..
	swap	d0
	move.l	d0,MSDE_Time(a2)	;..to Disk name..
	clr.l	-(sp)
	move.l	a2,-(sp)
	bsr	WriteXMSDE		;..and write back
	addq.l	#8,sp
sdi_update:
	moveq.l	#TRUE,d0		;"immediately"
	bsr	UpdateDisk
	move.l	d0,d2			;a failed write-back is not "OK"
sdi_end:
	bsr	CacheFree
	move.l	d2,d0
	movem.l	(sp)+,d2/a2
	unlk	a5
	rts

sdi_ndos:
	move.w	#225,ErrorNum(a4)
	bra	sdi_end

;*** Block cache *******************************************
;--- set parameters ----------------------------------------
; d0 -> # bufs

CacheSet:
CacheResize:
	moveq.l	#0,d0
	move.w	NumBuffers(a4),d0	;# buffers..
	bgt	crs_1

	moveq.l	#1,d0			;at least 1
	move.w	d0,NumBuffers(a4)
crs_1:
	moveq.l	#0,d1
	move.l	ClusterBlocks(a4),d1
	beq	crs_end			;Geometry not yet known

	add.l	d1,d0
	subq.l	#1,d0			;..round up to..
	swap	d1
	tst.w	d1
	bne	crs_min			;65536 blocks/cluster
	swap	d1
	divu.w	d1,d0
	moveq.l	#3,d1
	cmp.w	d1,d0
	bcc	crs_2
crs_min:
	moveq.l	#3,d0			;..at least 3 (see MoveXMSDE())..
crs_2:
	move.w	d0,NormBufsNum(a4)	;..whole access windows
	ext.l	d0
	lsr.l	#1,d0			;reserve 1/2 of buffers for..
	move.w	d0,DirBufsMin(a4)	;..dirs
	move.l	ClusterBlocks(a4),d0
	move.w	BlockShift(a4),d1
	bra	crs_dtest
crs_dirty:
	lsr.l	#1,d0
	addq.w	#1,d1			;a flag covers more blocks..
crs_dtest:
	cmp.l	#128,d0
	bhi	crs_dirty		;..until BB_DirtyFlags has room for all
	move.w	d1,DirtyShift(a4)
	moveq.l	#0,d0
	move.w	NumBuffers(a4),d0	;# bufs
crs_end:
	rts

;--- free all buffers --------------------------------------

CacheFree:
	move.l	BufList(a4),a0		;LH_Head
	tst.l	(a0)
	beq.s	cafr_single		;thats all

	bsr	FreeBlockBuf
	tst.l	d0
	bne.s	CacheFree
	rts
cafr_single:
	move.l	SingleBuf(a4),d0
	beq.s	CacheInit

	move.l	d0,a1
	move.l	SingleSize(a4),d0
	CALLEXEC FreeMem

;--- start buffers -----------------------------------------

CacheInit:
	clr.l	SingleBuf(a4)
	lea	BufList(a4),a0
	bsr	InitList
	clr.w	NormBufsUsed(a4)
	clr.w	DirBufsUsed(a4)
	lea	FAT32List(a4),a0
	bra	InitList		;caution!

;--- free 1 buffer -----------------------------------------
; a0 <- struct BlockBuffer *bb;

FreeBlockBuf:
	move.l	a2,-(sp)
	move.l	a0,a2
	tst.w	DiscardBuffers(a4)
	bne.s	fbb_1
	tst.w	BB_OpenCnt(a2)
	bpl.s	fbb_1			;block unchanged

	move.l	a2,a0
	bsr	WriteBBuf		;write back
	tst.l	d0
	beq.s	fbb_end
fbb_1:
	move.l	a2,a1
	bsr	MyRemove
	moveq.l	#BB_Data,d0
	add.l	ClusterSize(a4),d0
	move.l	a2,a1
	CALLEXEC FreeMem
	moveq.l	#-1,d0
fbb_end:
	move.l	(sp)+,a2
	rts

;--- write all buffers -------------------------------------

CacheFlush:
	move.l	d2,-(sp)
	move.l	SingleBuf(a4),d0
	beq.s	cafl_again

	move.l	d0,a0
	tst.w	BB_OpenCnt(a0)
	bpl.s	cafl_again

	bsr	WriteBBuf
	tst.l	d0
	beq.s	cafl_fail
cafl_again:
	moveq.l	#-1,d1
	move.l	BufList(a4),d0
cafl_next:
	move.l	d0,a0
	move.l	(a0),d0
	beq.s	cafl_check		;end of list

	tst.w	BB_OpenCnt(a0)		;the changed block..
	bpl.s	cafl_next

	move.l	BB_BlockNum(a0),d2
	cmp.l	d1,d2			;..of lowest #..
	bcc.s	cafl_next

	move.l	d2,d1
	move.l	a0,a1
	bra.s	cafl_next
cafl_check:
	moveq.l	#-1,d0
	cmp.l	d0,d1
	beq.s	cafl_end		;thats all

	move.l	a1,a0
	bsr	WriteBBuf		;..to write back
	tst.l	d0
	beq.s	cafl_fail
	bra.s	cafl_again
cafl_end:
	moveq.l	#-1,d0
cafl_fail:
	move.l	(sp)+,d2
	rts

;--- write back Disk ---------------------------------------
; <- BOOL immediate;
; -> BOOL success;

UpdateDisk:
	movem.l	d2-d3,-(sp)
	move.l	d0,d3			;immediate
	bsr	CheckWriteMedia
	bne.w	ud_fail
	btst	#3,NewFlags+1(a4)
	beq.s	ud_blocks
	bsr	WriteFAT
	tst.l	d0
	beq.s	ud_fail
ud_blocks:
	btst	#2,NewFlags+1(a4)
	beq.s	ud_check
	bsr	CacheFlush
	tst.l	d0
	beq.s	ud_fail
ud_check:
	tst.l	d3
	bne.s	ud_now
	moveq.l	#12,d0
	and.w	NewFlags(a4),d0
	beq.s	ud_now
	and.w	#~12,NewFlags(a4)
	bsr	DoTimer
	bra.s	ud_ok
ud_now:
	btst	#1,NewFlags+1(a4)
	beq.s	ud_publish
	bsr	DiskUpdate
	tst.l	d0
	bne.s	ud_fail
ud_publish:
	bsr	UpdateFSInfo		;metadata and its flush precede the count
	tst.l	d0
	beq.s	ud_fail
	bsr	FinishDirtyCycle
	tst.l	d0
	beq.s	ud_fail
ud_stop:
	btst	#0,NewFlags+1(a4)
	beq.s	ud_done
	bsr	DiskMotorOff
ud_done:
	clr.w	NewFlags(a4)
ud_ok:
	moveq.l	#TRUE,d0
	bra.s	ud_end
ud_fail:
	bsr	LatchWriteFault
	bsr	CheckMedia
	bne.s	ud_failed
	btst	#0,NewFlags+1(a4)
	beq.s	ud_failed
	bsr	DiskMotorOff
ud_failed:
	clr.w	NewFlags(a4)		;stop idle retries; buffers stay dirty
	moveq.l	#0,d0
ud_end:
	movem.l	(sp)+,d2-d3
	rts

;--- media identity and FAT[1] clean state -----------------

; Z means current medium with no latched write fault. Preserve arguments.
CheckWriteMedia:
	tst.w	WriteFault(a4)
	bne.s	cm_end			;otherwise continue with the media check

; All block transfers belong to MountGeneration, even if a requester
; clears DiskChanged. Preserve arguments; Z means the medium is current.
CheckMedia:
	move.l	d1,-(sp)
	move.l	MediaGeneration(a4),d1
	cmp.l	MountGeneration(a4),d1
	movem.l	(sp)+,d1
cm_end:
	rts

; -> BOOL. Invalidate the cached count before writing allocation metadata.
; SingleBuf can evict boot/FSInfo sectors here, never FAT windows or directories.
MarkFSInfoUnknown:
	movem.l	d1-d3/a0-a3,-(sp)
	bsr	CheckWriteMedia
	bne.s	mfu_fail
	tst.w	FATType(a4)
	bpl.s	mfu_ok
	tst.w	FSInfoUnknown(a4)
	bne.s	mfu_ok
	tst.l	FSInfoBlock(a4)
	beq.s	mfu_ok
	btst	#1,PhysFlags+1(a4)
	beq.s	mfu_fail
	tst.w	SoftLocked(a4)
	bne.s	mfu_fail
	move.w	#1,FSInfoUnknown(a4) ;recursion guard, rolled back on failure
	move.w	#1,FSInfoDirty(a4)
	move.l	FSInfoBlock(a4),d0
	bsr	ReadSingle
	tst.l	d0
	beq.s	mfu_fail
	move.l	d0,a1
	moveq.l	#-1,d1
	move.l	d1,488(a1)
	bsr	BlockChanged
	bsr	WriteBBuf
	tst.l	d0
	beq.s	mfu_fail
	bsr	DiskUpdate
	tst.l	d0
	bne.s	mfu_fail
mfu_ok:
	moveq.l	#-1,d0
	bra.s	mfu_end
mfu_fail:
	clr.w	FSInfoUnknown(a4)
	bsr	LatchWriteFault
	moveq.l	#0,d0
mfu_end:
	movem.l	(sp)+,d1-d3/a0-a3
	rts

; Fail closed until the next mount. Preserve I/O return registers.
LatchWriteFault:
	move.w	#1,WriteFault(a4)
	clr.w	CheckComplete(a4)
	move.l	#ID_WRITE_PROT,DiskState(a4)
	move.w	#225,ErrorNum(a4)
	rts

; Dirty state belongs to one mount. Probe every managed copy before writes.
InitDirtyState:
	ZCLRL_INIT d0
	ZCLRW	DirtyReady(a4),d0
	ZCLRW	DirtyEligible(a4),d0
	ZCLRW	DirtyCycle(a4),d0
	ZCLRW	DirtyIO(a4),d0
	tst.w	FATType(a4)
	beq.s	ids_ok
	moveq.l	#-1,d0			;probe only
	bsr	DirtySectors
	tst.l	d0
	beq.s	ids_end
	move.w	#1,DirtyReady(a4)
ids_ok:
	moveq.l	#-1,d0
ids_end:
	rts

; Called by _Write, including direct data writes. Internal marker I/O bypasses it.
BeginDirtyCycle:
	tst.w	DirtyCycle(a4)
	bne.s	bdc_skip
	tst.w	DirtyReady(a4)
	beq.s	bdc_skip
	tst.w	DirtyIO(a4)
	bne.s	bdc_skip
	movem.l	d1-d7/a0-a3/a6,-(sp)
	btst	#1,PhysFlags+1(a4)
	beq.s	bdc_fail
	tst.w	SoftLocked(a4)
	bne.s	bdc_fail
	move.w	#1,DirtyIO(a4)
	moveq.l	#0,d0			;clear clean bit
	bsr	DirtySectors
	tst.l	d0
	beq.s	bdc_fail
	bsr	DiskUpdate
	tst.l	d0
	bne.s	bdc_fail
	move.w	#1,DirtyCycle(a4)
	clr.w	DirtyIO(a4)
	moveq.l	#-1,d0
	bra.s	bdc_end
bdc_fail:
	clr.w	DirtyIO(a4)
	bsr	LatchWriteFault
	moveq.l	#0,d0
bdc_end:
	movem.l	(sp)+,d1-d7/a0-a3/a6
	rts

bdc_skip:
	moveq.l	#-1,d0
	rts

; Metadata must already be flushed. 2 means clean writes await their barrier.
RestoreCleanBit:
	bsr	CheckWriteMedia
	bne.s	rcb_fail
	tst.w	DirtyEligible(a4)
	beq.s	rcb_ok
	cmp.w	#1,DirtyCycle(a4)
	bne.s	rcb_ok
	tst.l	ReadFailures(a4)
	bne.s	rcb_ok
	tst.w	ScanActive(a4)
	bne.s	rcb_ok
	tst.l	BackgroundJob(a4)
	bne.s	rcb_ok
	cmp.l	#ID_VALIDATED,DiskState(a4)
	bne.s	rcb_ok
	btst	#1,PhysFlags+1(a4)
	beq.s	rcb_ok
	tst.w	SoftLocked(a4)
	bne.s	rcb_ok
	move.w	#1,DirtyIO(a4)
	moveq.l	#1,d0
	bsr	DirtySectors
	clr.w	DirtyIO(a4)
	tst.l	d0
	beq.s	rcb_fail
	move.w	#2,DirtyCycle(a4)
rcb_ok:
	moveq.l	#-1,d0
	bra.s	rcb_end
rcb_fail:
	bsr	LatchWriteFault
	moveq.l	#0,d0
rcb_end:
	rts

FinishDirtyCycle:
	bsr	RestoreCleanBit
	tst.l	d0
	beq.s	fdc_end
	cmp.w	#2,DirtyCycle(a4)
	bne.s	fdc_ok

; Flush published metadata; commit a restored clean bit only after success.
; Also called when FSInfo needs a barrier without a pending clean transition.
FlushDirtyCycle:
	bsr	DiskUpdate
	tst.l	d0
	bne.s	fdc_fail
	cmp.w	#2,DirtyCycle(a4)
	bne.s	fdc_ok
	clr.w	DirtyCycle(a4)
fdc_ok:
	moveq.l	#-1,d0
fdc_end:
	rts
fdc_fail:
	moveq.l	#0,d0
	rts

; d0=-1 probe, 0 dirty, 1 clean. Fresh on-disk sector per copy; no cache eviction.
; Only the clean bit changes. Cache copies receive the same bit, never the sector.
DirtySectors:
	movem.l	d1-d7/a0-a3/a6,-(sp)
	move.l	d0,d4
	moveq.l	#0,d0
	move.w	BlockSize(a4),d0
	move.l	BufMemType(a4),d1
	CALLEXEC AllocMem
	move.l	d0,a3
	tst.l	d0
	beq.w	dsct_fail
	moveq.l	#0,d2
	move.l	FATStartL(a4),d2
	add.l	FirstBlock(a4),d2
	moveq.l	#0,d3
	move.b	NumFATCopies(a4),d3
	beq.w	dsct_freefail
	moveq.l	#1,d7			;all copies clean until disproved
	moveq.l	#3,d5			;FAT16: byte 3, bit 7
	moveq.l	#7,d6
	tst.w	FATType(a4)
	bpl.s	dsct_loop
	exg	d5,d6			;FAT32: byte 7, bit 3
	cmp.w	#-2,FATType(a4)
	bne	dsct_loop
	move.l	FirstBlock(a4),d2	;exFAT: VolumeDirty, bit 1 of byte 106
	moveq.l	#106,d5			;of the boot sector
	moveq.l	#1,d6
dsct_loop:
	move.l	d2,d0
	moveq.l	#1,d1
	move.l	a3,a1
	bsr	_Read
	cmp.l	#1,d0
	bne.w	dsct_freefail
	move.l	a3,a0
	add.l	d5,a0
	tst.l	d4
	bpl.s	dsct_change
	cmp.w	#-2,FATType(a4)
	bne	dsct_fatbit
	btst	d6,(a0)
	beq	dsct_next		;exFAT: bit clear = clean
	moveq.l	#0,d7
	bra	dsct_next
dsct_fatbit:
	btst	d6,(a0)
	bne.s	dsct_next
	moveq.l	#0,d7
	bra.s	dsct_next
dsct_change:
	bsr	SetCleanByte
	move.l	d2,d0
	moveq.l	#1,d1
	move.l	a3,a0
	bsr	_Write
	cmp.l	#1,d0
	bne.s	dsct_freefail
	bsr	SyncCleanCache
dsct_next:
	add.l	BlocksPerFAT(a4),d2
	subq.w	#1,d3
	bne.s	dsct_loop
	tst.l	d4
	bpl.s	dsct_success
	move.w	d7,DirtyEligible(a4)
dsct_success:
	moveq.l	#-1,d7
	bra.s	dsct_free
dsct_freefail:
	moveq.l	#0,d7
dsct_free:
	moveq.l	#0,d0
	move.w	BlockSize(a4),d0
	move.l	a3,a1
	CALLEXEC FreeMem
	move.l	d7,d0
	bne.s	dsct_end
dsct_fail:
	tst.l	d4
	bpl.s	dsct_fault
	bsr	CheckMedia
	bne.s	dsct_fault
	moveq.l	#-1,d0			;unknown initial state: allow mount, never clean
	bra.s	dsct_end
dsct_fault:
	bsr	LatchWriteFault
	moveq.l	#0,d0
dsct_end:
	movem.l	(sp)+,d1-d7/a0-a3/a6
	rts

; a0 -> flag byte, d6 -> bit, d4 -> desired clean state.
SetCleanByte:
	cmp.w	#-2,FATType(a4)
	beq	scb_exfat
	tst.l	d4
	beq.s	scb_dirty
	bset	d6,(a0)
	rts
scb_dirty:
	bclr	d6,(a0)
	rts
scb_exfat:
	tst.l	d4
	beq	scb_xdirty
	bclr	d6,(a0)			;exFAT: clean = VolumeDirty cleared
	rts
scb_xdirty:
	bset	d6,(a0)
	bclr	#3,(a0)			;ClearToZero
	st	112-106(a0)		;PercentInUse: not kept up to date
	rts

; Preserve pending allocation changes and dirty flags in every resident copy.
SyncCleanCache:
	move.l	SingleBuf(a4),d0
	beq.s	scc_fat
	move.l	d0,a1
	cmp.l	BB_BlockNum(a1),d2
	bne.s	scc_fat
	lea	BB_Data(a1),a0
	add.l	d5,a0
	bsr	SetCleanByte
scc_fat:
	move.l	FATBuffer(a4),d0
	beq.s	scc_end
	move.l	d0,a0
	move.w	FATType(a4),d0
	bmi.s	scc_windows
	add.l	d5,a0
	bra.s	SetCleanByte
scc_windows:
	addq.w	#1,d0
	bne	scc_end			;exFAT: the marker is not in the FAT
	move.l	FAT32List(a4),a1
scc_loop:
	tst.l	(a1)
	beq.s	scc_end
	tst.l	F32B_Start(a1)
	bne.s	scc_next
	lea	F32B_Data(a1),a0
	add.l	d5,a0
	bsr	SetCleanByte
scc_next:
	move.l	(a1),a1
	bra.s	scc_loop
scc_end:
	rts

;--- read FileSysInfoBlock ---------------------------------
; Layout: "RRaA" at 0, "rrAa" at 484, free count at 488, first-free hint
; at 492, $55aa at 510.
;
; -> d0 = free clusters, d1 = first free cluster, or d0 = -1

ReadFSInfo:
	movem.l	d2-d3/a0,-(sp)
	move.l	FSInfoBlock(a4),d0
	beq.s	rfsi_bad		;FAT12/16, or no block recorded

	bsr	ReadSingle
	tst.l	d0
	beq.s	rfsi_bad		;unreadable

	move.l	d0,a0
	cmp.l	#"RRaA",(a0)
	bne.s	rfsi_bad
	cmp.l	#"rrAa",484(a0)
	bne.s	rfsi_bad
	cmp.w	#$55aa,510(a0)
	bne.s	rfsi_bad

	move.l	488(a0),d2		;free count, little endian
	ReverseL d2
	moveq.l	#-1,d0
	cmp.l	d0,d2
	beq.s	rfsi_bad		;"unknown"

	move.l	LastCluster(a4),d0
	cmp.l	d0,d2
	bhi.s	rfsi_bad		;more free than the volume holds

	move.l	492(a0),d3		;first free hint, little endian
	ReverseL d3
	moveq.l	#2,d1
	cmp.l	d1,d3
	bcs.s	rfsi_hint		;below the first data cluster
	cmp.l	d0,d3
	bhi.s	rfsi_hint		;past the end
	move.l	d3,d1
rfsi_hint:
	move.l	d2,d0
	bra.s	rfsi_end

rfsi_bad:
	moveq.l	#-1,d0
rfsi_end:
	movem.l	(sp)+,d2-d3/a0
	rts

;--- update FileSysInfoBlock -------------------------------

UpdateFSInfo:
	movem.l	d1-d3/a0-a3,-(sp)
	bsr	CheckWriteMedia
	bne.w	ufsi_fail
	tst.w	FSInfoDirty(a4)
	beq.w	ufsi_ok
	tst.w	ScanActive(a4)
	bne.w	ufsi_ok
	cmp.l	#ID_VALIDATED,DiskState(a4)
	bne.w	ufsi_ok
	btst	#1,PhysFlags+1(a4)
	beq.w	ufsi_ok
	tst.w	SoftLocked(a4)
	bne.w	ufsi_ok
	move.l	FSInfoBlock(a4),d0
	beq.w	ufsi_ok
	bsr	ReadSingle
	tst.l	d0
	beq.s	ufsi_fail
	move.l	d0,a1
	move.l	FreeClusters(a4),d1
	ReverseL d1
	move.l	NextFreeCluster(a4),d2
	ReverseL d2
	move.l	d1,488(a1)
	move.l	d2,492(a1)
	move.w	#1,FSInfoUnknown(a4) ;publication must not invalidate itself
	bsr	BlockChanged
	bsr	WriteBBuf
	clr.w	FSInfoUnknown(a4)
	tst.l	d0
	beq.s	ufsi_fail
	bsr	RestoreCleanBit
	tst.l	d0
	beq.s	ufsi_fail
	bsr	FlushDirtyCycle
	tst.l	d0
	beq.s	ufsi_fail
	clr.w	FSInfoDirty(a4)
ufsi_ok:
	moveq.l	#-1,d0
	bra.s	ufsi_end
ufsi_fail:
	bsr	LatchWriteFault
	moveq.l	#0,d0
ufsi_end:
	movem.l	(sp)+,d1-d3/a0-a3
	rts

;*** Timing control ****************************************
;--- start timeout -----------------------------------------

DoTimer:
	move.l	TimeRequest(a4),a1
	CALLEXEC CheckIO
	tst.l	d0
	beq.s	doti_end		;timeout still running

	move.l	TimeRequest(a4),a1
	CALLEXEC WaitIO			;get back TimeRequest
	move.l	TimeRequest(a4),a1
	move.w	#TR_ADDREQUEST,IO_Command(a1)
	moveq.l	#1,d0
	move.l	d0,TR_Seconds(a1)	;1 second
	clr.l	TR_Micros(a1)		;0 microseconds
	CALLEXEC SendIO			;restart timer
doti_end:
	rts

;--- report diskchange -------------------------------------

ChangeReport:
	move.l	InputRequest(a4),a1
	CALLEXEC WaitIO
	lea	InputEvent+IE_TimeStamp(a4),a0
	move.l	TimeRequest(a4),a1
	move.l	IO_Device(a1),a6
	cmp.w	#36,LIB_Version(a6)
	bcs.s	cr_1			;next function needs V36

	jsr	GetSysTime(a6)		;current time
cr_1:
	lea	InputEvent(a4),a0
	clr.l	(a0)+			;IE_NextEvent
	moveq.l	#IECLASS_DISKREMOVED,d0
	tst.w	PhysFlags(a4)
	beq.s	cr_2

	moveq.l	#IECLASS_DISKINSERTED,d0
cr_2:
	ror.l	#8,d0
	move.l	d0,(a0)+		;IE_Class ff.
	move.w	#IEQUAL_MULTIBROADCAST,(a0)+
	clr.l	(a0)			;IE_Addr

	move.l	InputRequest(a4),a1
	move.w	#IND_WRITEEVENT,IO_Command(a1)
	moveq.l	#IE_Sizeof,d0
	move.l	d0,IO_Length(a1)
	lea	InputEvent(a4),a0
	move.l	a0,IO_Data(a1)
	CALLEXEC SendIO			;post report
	rts

;*** disk block access *************************************
;--- read blocks -------------------------------------------
; d0 <- Block #
; d1 <- block count
; a1 <- &target
; d0 -> blocks read

_Read:
	movem.l	d2-d6/a2-a3,-(sp)
	move.l	d0,d2
	move.l	d0,LastReadBlock(a4)	;for debugging
	move.l	d1,d4
	moveq.l	#0,d5
	move.l	a1,a3
	move.l	DiskRequest(a4),a2
_r_group:
	bsr	CheckMedia
	bne.w	_r_giveup
	move.w	ReadCmd(a4),d0
	move.w	#READ10<<8|SCSIF_READ,d1
	bsr	TransferPart
	bsr	CheckMedia
	bne.w	_r_giveup
	bsr	DiskSense
	move.b	d0,LastReadError(a4)
	bne.s	_r_error
	cmp.l	IO_Actual(a2),d6
	beq.s	_r_gnext
	moveq.l	#IOERR_BADLENGTH,d0
	move.b	d0,LastReadError(a4)
	bra.s	_r_error
_r_gnext:
	add.l	d6,a3			;bump &target
	add.l	d3,d2			;bump Block #
	add.l	d3,d5
	sub.l	d3,d4
	bgt.w	_r_group
_r_end:
	or.w	#1,NewFlags(a4)		;Motor running
	move.l	d5,d0
	movem.l	(sp)+,d2-d6/a2-a3
	rts

_r_error:
	move.l	UIText+4*4(a4),a0
	bsr	TransferError
	bne.w	_r_group		;"repeat"
_r_giveup:
	moveq.l	#0,d5
	addq.l	#1,ReadFailures(a4)
	move.w	#225,ErrorNum(a4)
	bra.s	_r_end

;--- write 1 block -----------------------------------------
; d0 <- relative Block #
; a0 <- &data
; d0 -> 1 (success) or 0

_WBlock:
	add.l	FirstBlock(a4),d0
	moveq.l	#1,d1			;continued below

;--- write blocks ------------------------------------------
; d0 <- Block #
; d1 <- block count
; a0 <- &source
; d0 -> blocks read

_Write:
	movem.l	d2-d6/a2-a3,-(sp)
	move.l	d0,d2
	move.l	d1,d4
	moveq.l	#0,d5
	move.l	a0,a3
	move.l	DiskRequest(a4),a2
_w_group:
	bsr	CheckWriteMedia
	bne.w	_w_giveup
	tst.w	DiscardBuffers(a4)
	bne.w	_w_giveup
	bsr	BeginDirtyCycle
	tst.l	d0
	beq.w	_w_giveup
	move.w	WriteCmd(a4),d0
	move.w	#WRITE10<<8|SCSIF_WRITE,d1
	bsr	TransferPart
	bsr	CheckMedia
	bne.w	_w_giveup
	bsr	DiskSense
	tst.b	d0
	bne.s	_w_error
	cmp.l	IO_Actual(a2),d6
	beq.s	_w_gnext
	moveq.l	#IOERR_BADLENGTH,d0
	bra.s	_w_error
_w_gnext:
	add.l	d6,a3			;bump &target
	add.l	d3,d2			;bump Block #
	add.l	d3,d5
	sub.l	d3,d4
	bgt.w	_w_group
_w_end:
	or.w	#3,NewFlags(a4)		;Motor running & Update needed
	move.l	d5,d0
	movem.l	(sp)+,d2-d6/a2-a3
	rts

_w_error:
	move.l	UIText+5*4(a4),a0
	bsr	TransferError
	bne.w	_w_group		;"repeat"
_w_giveup:
	moveq.l	#0,d5
	bsr	LatchWriteFault
	move.w	#225,ErrorNum(a4)
	bra.s	_w_end

;--- transfer the next part of a request -------------------
; d0 <- trackdisk command, d1 <- SCSI opcode << 8 + direction;
; d2 <- Block #, d4 <- # blocks to go, a2 <- &DiskRequest, a3 <- &data;
; d0 -> IO_Error, d3 -> # blocks in this part, d6 -> its length in bytes

TransferPart:
	move.w	d1,-(sp)
	move.w	d0,IO_Command(a2)
	move.l	EnvecBuf+DE_MaxTransfer(a4),d0
	move.w	BlockShift(a4),d1
	lsr.l	d1,d0
	move.l	d4,d3
	cmp.l	d4,d0
	bcc.s	tpa_1

	move.l	d0,d3			;do it in portions
tpa_1:
	move.l	d3,d6
	lsl.l	d1,d6			;length in Bytes
	btst	#2,CmdFlags+1(a4)
	bne.s	tpa_scsi

	addq.l	#2,sp
	move.l	d6,IO_Length(a2)
	move.l	a3,IO_Data(a2)
	move.l	d2,d0
	rol.l	d1,d0
	move.l	BlockMask(a4),d1
	and.l	d0,d1
	move.l	d1,IO_Actual(a2)	;TD64: HighOffset
	eor.l	d1,d0
	move.l	d0,IO_Offset(a2)	;Byte-Offset
	ZCLRL_INIT d0			;offset stored; d0 is scratch
	ZCLRL	IO_SecLabel(a2),d0	;no sector label
	move.l	a2,a1
	bra	SafeDoIO
tpa_scsi:
	cmp.l	#$ffff,d3		;the command takes a 16-bit block count
	bls.s	tpa_go
	move.l	#$ffff,d3
	move.l	d3,d6
	lsl.l	d1,d6
tpa_go:
	move.w	(sp)+,d1
	move.w	d1,d0
	lsr.w	#8,d0
	bra	Do10byteScsi

; a0 <- &message, d0 <- IO_Error, d2 <- Block #, a2 <- &DiskRequest;
; Z clear -> try again

TransferError:
	move.l	d2,-(sp)		;Block #..
	move.l	a0,-(sp)
	move.l	d0,-(sp)		;IO_Error
	move.l	IO_Actual(a2),d0
	move.w	BlockShift(a4),d1
	lsr.l	d1,d0
	add.l	d0,8(sp)		;..of error
	bsr	DoRequest
	add.w	#12,sp
	tst.w	d0
	beq.s	tre_end
	tst.w	DiskChanged(a4)		;media swapped during the requester?
	seq	d0			;then abort: layout we cached is stale
	tst.b	d0
tre_end:
	rts

;--- shared SCSI 10-byte command builder/dispatcher --------
; d0 <- READ10 / WRITE10 opcode byte
; d1 <- SCSIF_READ / SCSIF_WRITE direction byte
; d2 <- starting block number (LBA, big-endian after the byte writes)
; d3 <- block count, low 16 bits (clobbered by the byte-swap)
; d6 <- transfer length in bytes
; a2 <- &IORequest (DiskRequest)
; a3 <- &data buffer
; uses a0/a1 as scratch; preserves d2/d6/a2/a3
; -> d0 from SafeDoIO (IO_Error)

Do10byteScsi:
	move.w	#HD_SCSICMD,IO_Command(a2)
	move.l	#SCSI_Sizeof,IO_Length(a2)
	lea	SCSIStruct(a4),a0
	move.l	a0,IO_Data(a2)
	move.l	a3,(a0)+		;SCSI_Data = &target
	move.l	d6,(a0)+		;SCSI_Length
	clr.l	(a0)+			;SCSI_Actual
	lea	SCSICmdLine(a4),a1
	move.l	a1,(a0)+		;SCSI_Command
	move.b	d0,(a1)+		;build command line
	ZCLRL_INIT d0			;d0 dead from here; zero it for every remaining clear
	ZCLRB	(a1)+,d0
	move.l	d2,(a1)+
	ZCLRB	(a1)+,d0
	rol.w	#8,d3
	move.b	d3,(a1)+
	rol.w	#8,d3
	move.b	d3,(a1)+
	ZCLRB	(a1),d0
	move.w	#10,(a0)+		;SCSI_CmdLength
	ZCLRW	(a0)+,d0		;SCSI_CmdActual
	move.b	d1,(a0)+		;SCSI_Flags
	ZCLRB	(a0)+,d0		;SCSI_Status
	ZCLRL	(a0)+,d0		;SCSI_SenseData
	ZCLRL	(a0),d0			;SCSI_SenseLength and SCSI_SenseActual
	move.l	a2,a1
	bsr	SafeDoIO
	move.l	SCSIStruct+SCSI_Actual(a4),IO_Actual(a2)
	rts

;--- read 1 Block ------------------------------------------
; d0 <- ULONG Block #;
; d0 -> BYTE *source;
; a0 -> struct BlockBuffer *bb;

ReadSingle:
	movem.l	d3/a2,-(sp)
	add.l	FirstBlock(a4),d0
	move.l	d0,d3			;absolute Block #
	move.l	SingleBuf(a4),a2
	move.l	a2,d0
	beq.s	rs_new

	cmp.l	BB_BlockNum(a2),d3
	beq.s	rs_ok

	tst.w	BB_OpenCnt(a2)
	bpl.s	rs_read

	move.l	a2,a0
	bsr	WriteBBuf
	tst.l	d0
	beq.s	rs_end
	bra.s	rs_read
rs_new:
	move.w	#4096,d1
	move.w	BlockSize(a4),d0
	cmp.w	d1,d0
	bcs.s	rs_alloc

	move.w	d0,d1
rs_alloc:
	moveq.l	#BB_Data,d0
	add.w	d1,d0
	move.l	d0,SingleSize(a4)
	move.l	BufMemType(a4),d1
	CALLEXEC AllocMem
	move.l	d0,a2
	move.l	d0,SingleBuf(a4)
	beq.s	rs_end
rs_read:
	move.l	#-1,BB_BlockNum(a2)
	ZCLRL_INIT d0
	ZCLRW	BB_OpenCnt(a2),d0
	ZCLRL	BB_DirtyFlags(a2),d0
	move.l	d3,d0
	moveq.l	#1,d1
	move.l	d1,BB_Blocks(a2)
	lea	BB_Data(a2),a1
	bsr	_Read
	tst.l	d0
	beq.s	rs_end

	move.l	d3,BB_BlockNum(a2)
rs_ok:
	move.l	a2,a0
	moveq.l	#BB_Data,d0
	add.l	a2,d0
rs_end:
	movem.l	(sp)+,d3/a2
	rts

;--- buffer for data on its way to memory the device cannot reach ---
; d0 -> BYTE *data, one cluster, valid until the next buffer is taken, or 0

BounceBuffer:
	moveq.l	#0,d0
	moveq.l	#RB_FILENEW,d1
	bsr	ReadBlocks
	tst.l	d0
	beq.s	bnb_end
	move.l	#-1,BB_BlockNum(a0)	;holds no blocks of the volume
	movem.l	d0/a0,-(sp)
	move.l	a0,a1
	bsr	MyRemove
	move.l	4(sp),a1
	lea	BufList(a4),a0
	bsr	MyAddTail		;first one to be taken again
	movem.l	(sp)+,d0/a0
bnb_end:
	rts

;--- read blocks cached ------------------------------------
; d0 <- ULONG Block #;
; d1 <- LONG mode;
; a0 <- ULONG BytesFromClusterStart if mode = RB_FILExxx
; d0 -> BYTE *data;
; d1 -> ULONG available length;
; a0 -> struct BlockBuffer *bb;

;Modus
RB_DIRNEW	= %010			;previous block contents irrelevant
RB_DIRREAD	= %011			;do read actually
RB_FILENEW	= %000			;same for file clusters
RB_FILEREAD	= %001

ReadDirBlock:
	moveq.l	#RB_DIRREAD,d1

ReadBlocks:
	movem.l	d2-d5/a2-a3,-(sp)
	cmp.l	RootDirEnd(a4),d0
	bcc.s	rbn_1

	or.w	#6,d1			;FAT12/16 root dir in separate buffer
rbn_1:
	add.l	FirstBlock(a4),d0
	move.l	d0,d3			;absolute Block #
	move.l	d1,d4			;mode
	btst	#1,d4
	bne.s	rbn_2			;in file mode..

	move.l	a0,d5			;..convert byte offset..
	add.l	BlockMask(a4),d5
	bcs.s	rbn_whole		;nearly 4 GBytes
	move.w	BlockShift(a4),d0
	lsr.l	d0,d5			;..into blocks..
	cmp.l	ClusterBlocks(a4),d5
	bls.s	rbn_2
rbn_whole:
	move.l	ClusterBlocks(a4),d5	;..and limit to Cluster size
rbn_2:

;- - scan buffers  - - - - - - - - - - - - - - - - - - - - -

	move.l	BufList(a4),d2
rbn_search:
	move.l	d2,a2
	move.l	(a2),d2
	beq.s	rbn_disk		;not found, read

	move.l	BB_BlockNum(a2),d0
	cmp.l	d0,d3
	bcs.s	rbn_search

	add.l	BB_Blocks(a2),d0
	cmp.l	d0,d3
	bcc.s	rbn_search

	cmp.l	BufList(a4),a2
	beq.s	rbn_found		;hit in first buffer

	move.l	a2,a1
	bsr	MyRemove
	lea	BufList(a4),a0
	move.l	a2,a1
	bsr	MyAddHead		;buffer to top of list
rbn_found:
	move.w	BB_Flags(a2),d0
	eor.w	d4,d0
	roxr.w	#2,d0
	bcc.s	rbn_4			;keep protection

	moveq.l	#-1,d0
	btst	#1,d4
	beq.s	rbn_3			;dir -> file

	moveq.l	#0,d5
	move.l	ClusterBlocks(a4),d5
	moveq.l	#1,d0			;file -> dir
rbn_3:
	add.w	d0,DirBufsUsed(a4)
	move.l	d5,BB_Blocks(a2)
	eor.w	#%010,BB_Flags(a2)
	bra.s	rbn_5
rbn_4:
	btst	#1,d4
	bne.s	rbn_5

	move.l	d5,BB_Blocks(a2)	;skip unused file blocks
rbn_5:
rbn_success:
	move.l	a2,a0
	move.w	BlockShift(a4),d2
	sub.l	BB_BlockNum(a2),d3
	move.l	BB_Blocks(a2),d1
	sub.l	d3,d1
	lsl.l	d2,d3
	lsl.l	d2,d1
	moveq.l	#BB_Data,d0
	add.l	d3,d0
	add.l	a2,d0
rbn_end:
	movem.l	(sp)+,d2-d5/a2-a3
	rts

;- - get a free buffer - - - - - - - - - - - - - - - - - - -

rbn_disk:
	lea	NormBufsUsed(a4),a3
	move.w	(a3),d0
	cmp.w	2(a3),d0
	bcc.s	rbn_reuse		;buffer count limit reached

	moveq.l	#BB_Data,d0
	add.l	ClusterSize(a4),d0
	move.l	BufMemType(a4),d1
	CALLEXEC AllocMem
	move.l	d0,a2
	tst.l	d0
	bne.w	rbn_init		;allocate new buffer
rbn_reuse:
	move.l	BufList+8(a4),d2	;LH_TailPred
rbn_rsearch:
	move.l	d2,a2
	move.l	4(a2),d2
	beq.w	rbn_rnotfound

	move.w	BB_OpenCnt(a2),d0
	bpl.s	rbn_rclean
	tst.w	WriteFault(a4)
	bne.s	rbn_rsearch		;can not be written back
rbn_rclean:
	and.w	#$7fff,d0
	bne.s	rbn_rsearch		;this one still in use

	move.w	BB_Flags(a2),d0
	eor.w	d4,d0
	roxr.w	#2,d0
	bcc.s	rbn_rok			;keep protection

	btst	#1,d4
	bne.s	rbn_rok			;file -> dir

	move.w	DirBufsMin(a4),d0
	cmp.w	DirBufsUsed(a4),d0
	bcc.s	rbn_rsearch		;keep a minimum count of dir buffers

rbn_rok:
	tst.w	BB_OpenCnt(a2)
	bpl.s	rbn_nowfree		;reuse buffer

	move.l	a2,a0
	bsr	WriteBBuf
	tst.l	d0
	beq.w	rbn_end
rbn_nowfree:
	; Reclassify only after write-back; failure keeps the old buffer intact.
	move.w	BB_Flags(a2),d0
	eor.w	d4,d0
	btst	#1,d0
	beq.s	rbn_unlink
	eor.w	#%010,BB_Flags(a2)
	moveq.l	#1,d1
	btst	#1,d4
	bne.s	rbn_class
	neg.w	d1
rbn_class:
	add.w	d1,DirBufsUsed(a4)
rbn_unlink:
	move.l	a2,a1
	bsr	MyRemove
	move.w	2(a3),d0
	cmp.w	(a3),d0
	bcc.s	rbn_setup		;too many buffers,..

	btst	#1,d4
	beq.s	rbn_free

	subq.w	#1,DirBufsUsed(a4)
rbn_free:
	move.l	a2,a0
	bsr	FreeBlockBuf		;..free one and search on
	subq.w	#1,(a3)			;one less
	bra.w	rbn_reuse

rbn_rnotfound:				;worst case..
	moveq.l	#BB_Data,d0
	add.l	ClusterSize(a4),d0
	move.l	BufMemType(a4),d1
	CALLEXEC AllocMem		;..try again new buffer
	move.l	d0,a2
	tst.l	d0
	beq.w	rbn_nomem
rbn_init:
	move.w	d4,BB_Flags(a2)
	addq.w	#1,(a3)			;one more
	btst	#1,d4
	beq.s	rbn_setup

	addq.w	#1,DirBufsUsed(a4)
rbn_setup:
	moveq.l	#0,d1
	lea	BB_DirtyFlags(a2),a1
	move.l	d1,(a1)+
	move.l	d1,(a1)+
	move.l	d1,(a1)+
	move.l	d1,(a1)			;clear "dirty" flags
	moveq.l	#0,d2
	move.l	ClusterBlocks(a4),d2			;normal Cluster, mostly
	move.l	d3,d0			;absolute Block #
	sub.l	FirstBlock(a4),d0	;relative Block #
	beq.s	rbn_sfix		;special case: direct transfer emulation

	move.l	d0,d1
	sub.l	RootDirEnd(a4),d1
	bcc.s	rbn_scluster		;a data cluster

	sub.l	RootStartBlock(a4),d0	;FAT12/16 root dir
	and.l	ClusterBlockMask(a4),d0
	sub.l	d0,d1
	add.l	d2,d1
	ble.s	rbn_sfix

	sub.l	d1,d2			;limit to root length
	bra.s	rbn_sfix
rbn_scluster:
	move.l	ClusterBlockMask(a4),d0
	and.l	d1,d0
	btst	#1,d4
	bne.s	rbn_sfix

	move.l	d5,d2			;skip unused file blocks
rbn_sfix:
	move.l	d3,d1
	sub.l	d0,d1
	move.l	d1,BB_BlockNum(a2)
	move.l	d2,BB_Blocks(a2)
	clr.w	BB_OpenCnt(a2)
	lea	BufList(a4),a0
	move.l	a2,a1
	bsr	MyAddHead		;buffer back in List
	btst	#0,d4
	beq.w	rbn_success		;previous block contents not needed

;- - now actually do read  - - - - - - - - - - - - - - - - -

	move.l	BB_BlockNum(a2),d0
	move.l	BB_Blocks(a2),d1
	move.l	a2,a1
	add.w	#BB_Data,a1
	bsr	_Read
	tst.l	d0
	bne.w	rbn_success		;OK

	moveq.l	#-1,d0
	move.l	d0,BB_BlockNum(a2)
	move.w	#225,ErrorNum(a4)
	moveq.l	#0,d0			;read error, return NULL
	bra.w	rbn_end

rbn_nomem:
	move.w	#103,ErrorNum(a4)	;better luck next time
	moveq.l	#0,d0
	bra.w	rbn_end

;--- write back 1 buffer -----------------------------------
; a0 <- struct BlockBuffer *bb;

WriteBBuf:
	movem.l	d2-d5/a2-a3,-(sp)
	move.l	a0,a2			;&BlockBuffer
	move.l	BB_Blocks(a2),d3
	ble.w	wbb_ok			;nothing to do
	subq.l	#1,d3
	move.w	DirtyShift(a4),d0
	sub.w	BlockShift(a4),d0
	lsr.l	d0,d3
	addq.l	#1,d3			;# flags
	tst.w	BB_OpenCnt(a2)
	bpl.w	wbb_ok
	bsr	MarkFSInfoUnknown
	tst.l	d0
	beq.w	wbb_end

	moveq.l	#-1,d2
	moveq.l	#0,d4			;flag #
	lea	BB_DirtyFlags(a2),a3
wbb_block:
	moveq.l	#31,d0
	and.l	d4,d0
	bne.s	wbb_test

	move.l	(a3)+,d5
wbb_test:
	add.l	d5,d5
	bcc.s	wbb_no

	tst.l	d2
	bpl.s	wbb_next

	move.l	d4,d2			;first flag set
	bra.s	wbb_next
wbb_no:
	tst.l	d2
	bmi.s	wbb_next

	move.l	d2,d0
	move.w	DirtyShift(a4),d1
	lsl.l	d1,d0
	lea	BB_Data(a2,d0.l),a0
	sub.w	BlockShift(a4),d1
	lsl.l	d1,d2			;first Block
	move.l	d4,d0
	lsl.l	d1,d0
	move.l	BB_Blocks(a2),d1
	cmp.l	d0,d1
	bls.s	wbb_len			;the last flag covers less
	move.l	d0,d1
wbb_len:
	sub.l	d2,d1
	move.l	d2,d0
	add.l	BB_BlockNum(a2),d0
	move.l	d1,-(sp)
	bsr	_Write
	cmp.l	(sp)+,d0
	bne.s	wbb_fail
	moveq.l	#-1,d2
wbb_next:
	addq.l	#1,d4
	subq.l	#1,d3
	bgt.s	wbb_block
	beq.s	wbb_no
wbb_ok:
	ZCLRL_INIT d0
	ZCLRL	BB_DirtyFlags(a2),d0
	ZCLRL	BB_DirtyFlags+4(a2),d0
	ZCLRL	BB_DirtyFlags+8(a2),d0
	ZCLRL	BB_DirtyFlags+12(a2),d0
	and.w	#$7fff,BB_OpenCnt(a2)
	moveq.l	#-1,d0
	bra.s	wbb_end
wbb_fail:
	moveq.l	#0,d0
wbb_end:
	movem.l	(sp)+,d2-d5/a2-a3
	rts

;--- set dirty flags ---------------------------------------
; preserve all registers

; d0 <- &data inside buffer or 0
; a0 <- &BlockBuffer

BlockChanged:
	movem.l	d0-d1/a0,-(sp)
	or.w	#$8000,BB_OpenCnt(a0)
	or.w	#4,NewFlags(a4)		;"data blocks changed"
	sub.l	a0,d0
	moveq.l	#BB_Data,d1
	sub.l	d1,d0
	move.w	DirtyShift(a4),d1
	lsr.l	d1,d0
	moveq.l	#7,d1
	and.l	d0,d1
	eor.w	#7,d1
	lsr.l	#3,d0
	add.w	#BB_DirtyFlags,a0
	add.l	d0,a0
	bset	d1,(a0)
	movem.l	(sp)+,d0-d1/a0
	rts


; a0 <- &BlockBuffer
; a1 <- &data inside buffer
; d0 <- data length

SetDirty:
	movem.l	d0-d3/a1,-(sp)
	tst.l	d0
	ble.s	sdr_ok			;nothing to do

	move.l	a1,d2
	sub.l	a0,d2
	moveq.l	#BB_Data,d1
	sub.l	d1,d2
	bmi.s	sdr_end			;invalid data start

	moveq.l	#-1,d3
	add.l	d2,d3
	add.l	d0,d3
	cmp.l	ClusterSize(a4),d3
	bcc.s	sdr_end			;length invalid

	move.w	DirtyShift(a4),d1
	lsr.l	d1,d2			;first flag
	lsr.l	d1,d3
	addq.l	#1,d3
	sub.l	d2,d3			;# flags
sdr_loop:
	move.l	d2,d1
	lsr.l	#3,d1
	lea	BB_DirtyFlags(a0),a1
	add.l	d1,a1
	moveq.l	#7,d1
	and.l	d2,d1
	eor.w	#7,d1
	bset	d1,(a1)
	addq.l	#1,d2
	subq.l	#1,d3
	bgt.s	sdr_loop
sdr_ok:
	or.w	#$8000,BB_OpenCnt(a0)
	or.w	#4,NewFlags(a4)		;" data blocks changed"
sdr_end:
	movem.l	(sp)+,d0-d3/a1
	rts

;*** find and check volume *********************************
;--- set initial parameters --------------------------------
;preserve all registers

;--- FirstBlock in another block size --------------------------
; d0.w = new block size (power of two). FirstBlock counts blocks of
; BlockSize/BlockShift; it is converted to blocks of d0.w.
; Out: Z clear on success; Z set when FirstBlock is not a whole number of
; new blocks or does not fit 32 bits (FirstBlock unchanged).

RescaleFirst:
	movem.l	d0-d1/d3,-(sp)
	and.l	#$ffff,d0
	LOG2
	sub.w	BlockShift(a4),d0	;d0 = new shift - old shift
	move.l	FirstBlock(a4),d1
	move.l	d1,d3
	tst.w	d0
	bmi.s	rsf_smaller
	lsr.l	d0,d1			;larger blocks: divide..
	move.l	d1,d3
	lsl.l	d0,d3			;..exactly
	bra.s	rsf_check
rsf_smaller:
	neg.w	d0
	lsl.l	d0,d1			;smaller blocks: multiply..
	move.l	d1,d3
	lsr.l	d0,d3			;..without losing bits
rsf_check:
	cmp.l	FirstBlock(a4),d3
	bne.s	rsf_fail
	move.l	d1,FirstBlock(a4)
	moveq.l	#1,d0			;Z clear
	movem.l	(sp)+,d0-d1/d3
	rts
rsf_fail:
	moveq.l	#0,d0			;Z set
	movem.l	(sp)+,d0-d1/d3
	rts

SetIntParams:
	movem.l	d0-d1,-(sp)
	moveq.l	#0,d0
	move.w	BlockSize(a4),d0
	subq.l	#1,d0
	move.l	d0,BlockMask(a4)
	addq.l	#1,d0
	LOG2
	move.w	d0,BlockShift(a4)
	move.w	d0,DirtyShift(a4)
	move.w	d0,d1
	move.l	PhysSize(a4),d0
	LOG2
	sub.w	d1,d0
	move.w	d0,PhysShift(a4)	;normal 0
	movem.l	(sp)+,d0-d1
	rts


;--- validate boot block -----------------------------------
; a0 <-> &block contents
; d0  -> BOOL OK;

IsBootBlock:
	move.l	(a0),d1
	move.l	d1,BootSignature(a4)	;debugging
	cmp.b	#$e9,(a0)		;i80x86 word branch
	beq.s	ibb_bscheck

	and.l	#$ff80ff00,d1
	cmp.l	#$eb009000,d1		;i80x86 byte branch.. + NOP
	bne.s	ibb_error

	move.b	1(a0),d1		;for PalmOS memory cards..
	beq.s	ibb_bscheck		;..without boot code

	cmp.b	#36,d1			;..at least behind parameter block
	blt.s	ibb_error
ibb_bscheck:
	;Reject NTFS (OEM ID "NTFS    " at offset 3). 3(a0) is an odd
	;address, so a `cmp.l #"NTFS",3(a0)` would Address-Error on 68000.
	;Check byte at offset 3 first, then the remaining aligned long.
	cmp.b	#'N',3(a0)		;NTFS OEM ID byte 0..
	bne.s	ibb_not_ntfs
	cmp.l	#"TFS ",4(a0)		;..bytes 1..4 (aligned long)
	beq.w	ibb_error		;NTFS volume - not a FAT filesystem
ibb_not_ntfs:

	moveq.l	#0,d1
	move.b	13(a0),d1		;Blocks/Cluster..
	beq.s	ibb_error		;..is null..

	move.l	d1,d0
	LOG2
	bclr	d0,d1
	tst.l	d1
	bne.s	ibb_error		;..or no power of 2

	move.b	12(a0),d1
	lsl.w	#8,d1
	move.b	11(a0),d1		;logical Block size..
	move.l	d1,d0
	LOG2
	cmp.w	#9,d0
	bcs.s	ibb_error		;..is < 512,..

	cmp.w	#13,d0
	bcc.s	ibb_error		;..> 4096..

	bclr	d0,d1
	tst.l	d1
	bne.s	ibb_error		;..or no power of 2

	moveq.l	#-1,d0			;"OK"
ibb_end:
	rts

ibb_error:
;	An exFAT boot sector has a null BPB, so it ends up here.
	cmp.b	#'E',3(a0)		;exFAT OEM ID "EXFAT   "..
	bne	ibb_fail
	cmp.l	#"XFAT",4(a0)
	bne	ibb_fail
	cmp.w	#"  ",8(a0)
	bne	ibb_fail
	cmp.b	#' ',10(a0)
	bne	ibb_fail
	moveq.l	#0,d1
	move.b	108(a0),d1		;log2 Bytes/Block..
	cmp.b	#9,d1
	bcs	ibb_fail		;..is < 512 or..
	cmp.b	#12,d1
	bhi	ibb_fail		;..> 4096
	add.b	109(a0),d1		;log2 Bytes/Cluster
	cmp.b	#25,d1
	bhi	ibb_fail		;exFAT limit is 32 Mbyte
	moveq.l	#-1,d0			;"OK"
	bra	ibb_end
ibb_fail:
	moveq.l	#0,d0
	bra.s	ibb_end

;===========================================================
; ScanViaPtable - resolve the selected partition through
; ptable.library v2 + partition.resource instead of parsing the
; MBR/GPT tables here. The walker lives in exactly one binary
; (ptable.library, shipped in LIBS:); fat95 is a pure consumer, so
; cfd and fat95 share one partition-table codebase.
;
; Only the auto-detect path uses this (explicit-geometry mounts set
; SearchMode and never reach here). Hard requirement: if
; ptable.library v2 is absent, auto-detect fails (d0 = 0).
;
; In : a4 = handler base (DevName / UnitNumber / PartitionSelector set)
; Out: d0 = 1 and FirstBlock/TotalBlocks/FATType/HiddenBlocks set, or 0
; Preserves every other register (GetDiskParams keeps d3 = disk status).
;===========================================================
_LVOScanPartitions    = -36
_LVORegisterPartition = -54
_LVOMarkAbsent        = -60
_LVOUnregisterPartition = -66
_LVOSetPartitionFs    = -72

;-- partition.resource / PartEntry offsets, mirror of ptable_pub.i,
;   The resource ABI is append-only, fields are only ever added at the
;   end (never inserted), so these offsets stay valid against any newer
;   publisher. PRES_Layout below exists when the resource header's
;   lib_PosSize >= 98; a value below PRES_LAYOUT_MIN means an old
;   pre-v2 layout we must not touch.
PRES_PartList	= 34
PRES_Layout	= 94			;UWORD layout version stamp
PRES_LAYOUT_MIN	= 2			;oldest layout these offsets fit
PENT_Device	= 14
PENT_Unit	= 18
PENT_PartIndex	= 22
PENT_Flags	= 27
PENT_StartLBA	= 32
PENT_BlockCount	= 36
PENT_DosType	= 40
PENT_DevNode	= 44
PEB_PRESENT	= 0			;pe_Flags bit: entry valid/present
PEB_MOUNTED	= 3			;pe_Flags bit: a DeviceNode serves the entry
PEB_MOUNTUSED	= 6			;pe_Flags bit: policy stamped by the mount
					;consumer (ptable_pub.i): a hand mountlist
					;may claim the entry although another
					;handler serves it

ScanViaPtable:
	movem.l	d1-d7/a0-a3/a5-a6,-(sp)
	clr.w	PartClaimed(a4)		;fresh detect: forget a previous refusal
;-- resource-first: if our partition is already published (cfd automount
;   already ran), use it directly - no device re-read, no scan.
	bsr	svp_pick
	tst.l	d0
	bne.s	svp_ok
;-- nothing usable yet (no cfd automount, fat95 is the first consumer):
;   bootstrap ptable, scan once to publish, then retry the lookup.
	bsr	_OpenPtable		;open ptable.library (ROM bootstrap if needed)
	move.l	d0,d7			;d7 = ptable.library base
	beq.s	svp_fail
	move.l	d7,a6
	move.l	DevName(a4),a1
	move.l	UnitNumber(a4),d0
	jsr	_LVOScanPartitions(a6)	;publish partitions to the resource
	move.l	d7,a1
	CALLEXEC CloseLibrary		;resource persists after close
	bsr	svp_pick
	tst.l	d0
	beq.s	svp_fail
svp_ok:
	moveq.l	#1,d0
	movem.l	(sp)+,d1-d7/a0-a3/a5-a6
	rts
svp_fail:
	moveq.l	#0,d0
	movem.l	(sp)+,d1-d7/a0-a3/a5-a6
	rts

;===========================================================
; svp_pick - locate this handler's partition in partition.resource
; WITHOUT scanning the device. In: a4 = handler base.
; Out: d0 = 1 with FirstBlock/TotalBlocks/HiddenBlocks/FATType/PartitionNum
;      set; or d0 = 0 if the resource is absent or has no usable entry.
; Only PRESENT FAT-dostype entries for DevName+Unit are eligible (a stale
; entry from a removed card has PEB_PRESENT clear and is skipped).
;===========================================================
svp_pick:
	movem.l	d2-d6/a0-a3/a5-a6,-(sp)
	lea	PartResName2(pc),a1
	CALLEXEC OpenResource
	tst.l	d0
	beq.w	svp_pfail
	move.l	d0,a2			;a2 = partition.resource
;-- layout guard: stamps exist when the header grew past the stamp
;   fields (lib_PosSize >= 98). A stamp older than what these offsets
;   need means an incompatible publisher (leave the resource alone).
	cmp.w	#98,18(a2)		;lib_PosSize
	bcs.s	svp_layok		;pre-stamp publisher -> assume v2
	cmp.w	#PRES_LAYOUT_MIN,PRES_Layout(a2)
	bcs.w	svp_pfail		;older layout -> unusable
svp_layok:
;-- target: selector n (1-based) picks pe_PartIndex n-1; 0 -> lowest index
	moveq.l	#0,d3
	move.b	PartitionSelector(a4),d3
	subq.l	#1,d3			;d3 = wanted index (-1 = lowest)
;-- ptable's writers rewrite the list under ptr_Lock; a reader must walk it
;   under Forbid (or take the lock), or a concurrent unmount frees entries
;   under this walk. The winner's fields are copied before the Permit.
	CALLEXEC Forbid
	sub.l	a5,a5			;a5 = selected entry (0 = none)
	move.l	#$7fffffff,d6		;d6 = lowest index seen
	lea	PRES_PartList(a2),a0
	move.l	(a0),a1			;a1 = first node
svp_walk:
	move.l	(a1),d0			;ln_Succ
	beq.s	svp_passend		;tail sentinel
	move.l	UnitNumber(a4),d1
	cmp.l	PENT_Unit(a1),d1
	bne.s	svp_wnext
	move.l	PENT_Device(a1),a0	;compare device name (C-strings)
	move.l	DevName(a4),a3
svp_sc:
	move.b	(a0)+,d0
	cmp.b	(a3)+,d0
	bne.s	svp_wnext
	tst.b	d0
	bne.s	svp_sc
;-- only PRESENT FAT-dostype entries count: the unified scanner also
;   publishes RDB entries (DOS\x, PFS\x, ...) a FAT handler must not pick,
;   and absent entries from a removed card must be skipped too
	move.l	PENT_DosType(a1),d1
	and.l	#$ffffff00,d1
	cmp.l	#"FAT"<<8,d1
	bne.s	svp_wnext
	btst	#PEB_PRESENT,PENT_Flags(a1)
	beq.s	svp_wnext
	move.l	PENT_PartIndex(a1),d1
	tst.l	d3
	bmi.s	svp_cand		;selector 0: any index is a candidate
	cmp.l	d3,d1
	bne.s	svp_wnext
svp_cand:
	cmp.l	d6,d1
	bge.s	svp_wnext		;keep the lowest; the first wins a tie
	move.l	d1,d6
	move.l	a1,a5
svp_wnext:
	move.l	(a1),a1			;ln_Succ
	bra.s	svp_walk
svp_passend:
	move.l	a5,d0
	beq.s	svp_pfail2		;no entry with that index -> not found
;-- a5 = selected partition entry
;-- ownership gate: a partition another handler already serves is not
;   eligible - two auto-detect handlers on one FAT volume corrupt it.
;   Our own mount passes (a persistent handler rebinding after a card
;   swap finds its entry MOUNTED by its own DeviceNode). The selector
;   stays positional: a taken partition FAILS the mount instead of
;   shifting the selection to another partition; accesses then report
;   ERROR 202 (object in use) via PartClaimed = 1.
;   The gate is overridden two ways, both at the user's own risk
;   (concurrent writes corrupt the FAT): an entry stamped PEB_MOUNTUSED
;   (the mount consumer's policy), or this mountlist's own "m" Control
;   option. Such a claim registers normally; ptable records it as an
;   extra-mount row of its own, never overlaying the owner's row.
	btst	#PEB_MOUNTED,PENT_Flags(a5)
	beq.s	svp_free
	move.l	PENT_DevNode(a5),d0
	cmp.l	DeviceNode(a4),d0
	beq.s	svp_free
	btst	#PEB_MOUNTUSED,PENT_Flags(a5)
	bne.s	svp_free
	btst	#5,CmdFlags(a4)		;word bit 13 = "m" option
	bne.s	svp_free
svp_deny:
	move.w	#1,PartClaimed(a4)
	bra.s	svp_pfail2
svp_free:
	move.l	PENT_StartLBA(a5),FirstBlock(a4)
	move.l	PENT_BlockCount(a5),TotalBlocks(a4)
	clr.l	HiddenBlocks(a4)
	move.w	#2,FATType(a4)		;auto width (refined from the boot block)
	addq.l	#1,d6			;from 1, 0 = no partition table
	move.w	d6,PartitionNum(a4)
	CALLEXEC Permit
	moveq.l	#1,d0
	movem.l	(sp)+,d2-d6/a0-a3/a5-a6
	rts
svp_pfail2:
	CALLEXEC Permit
svp_pfail:
	moveq.l	#0,d0
	movem.l	(sp)+,d2-d6/a0-a3/a5-a6
	rts

;===========================================================
; PublishViaPtable - register this device/unit in partition.resource.
; First ScanPartitions publishes the device's partitions as candidates
; (synthetic names, not mounted); then RegisterPartition overlays the volume
; this handler actually serves with its real DOS name (dn_Name) + mounted
; state, so an explicitly mounted volume shows e.g. "MS" instead of the
; synthesized automount name. Silent no-op if ptable.library is absent.
; In : a4 = handler base (DevName / UnitNumber / FirstBlock / TotalBlocks
;      / DeviceNode set)
;===========================================================
PublishViaPtable:
	movem.l	d0-d5/a0-a3/a6,-(sp)	;save working registers
	bsr	_OpenPtable		;open ptable.library (ROM bootstrap if needed)
	move.l	d0,a3			;a3 = ptable.library base
	beq.w	pvp_done
;-- publish candidates. ScanViaPtable already did this on the
;   partitioned path (PartitionNum != 0); scan here only for the
;   superfloppy path (PartitionNum == 0).
	tst.w	PartitionNum(a4)
	bne.s	pvp_overlay
	move.l	a3,a6
	move.l	DevName(a4),a1
	move.l	UnitNumber(a4),d0
	jsr	_LVOScanPartitions(a6)
pvp_overlay:
;-- overlay the served volume with its real DOS name + mounted state
;   (a claim over another handler's partition gets its own extra-mount
;   row from ptable, the owner's row is never overlaid)
	move.l	DeviceNode(a4),d0	;our DOS DeviceNode
	beq.s	pvp_close		;no node -> skip
	move.l	d0,a2			;a2 = devNode
	move.l	DOL_Name(a2),d0		;BPTR dn_Name
	beq.s	pvp_close		;no name -> skip
	lsl.l	#2,d0
	move.l	d0,a0			;a0 = name BSTR
	move.l	DevName(a4),a1
	move.l	UnitNumber(a4),d0
	move.l	FirstBlock(a4),d1
	move.l	TotalBlocks(a4),d2
	move.l	DeviceFlags(a4),d3	;flags we opened the device with
	move.l	EnvecBuf+DE_Control(a4),d4	;de_Control BPTR (0 = none)
	lsl.l	#2,d4			;-> APTR to control BSTR
	move.l	DosType(a4),d5		;the DosType this mount really carries
	move.l	d1,RegStart(a4)		;FirstBlock is rescaled with the block size
	move.l	a3,a6			;a6 = ptable base (a3 kept for CloseLibrary)
	jsr	_LVORegisterPartition(a6)
pvp_close:
	move.l	a3,a1
	CALLEXEC CloseLibrary
pvp_done:
	movem.l	(sp)+,d0-d5/a0-a3/a6
	rts

;===========================================================
; MarkAbsentViaPtable - on disk close/eject, clear PEB_PRESENT on this
; device+unit's partition.resource entries. The DOS node + handler stay.
; In : a4 = handler base (DevName / UnitNumber set). Preserves all registers.
;===========================================================
MarkAbsentViaPtable:
	movem.l	d0-d2/a0-a3/a6,-(sp)
	bsr	_OpenPtable		;open ptable.library (ROM bootstrap if needed)
	move.l	d0,a3			;a3 = ptable.library base
	beq.s	mav_done
	move.l	DevName(a4),a1
	move.l	UnitNumber(a4),d0
	move.l	a3,a6
	jsr	_LVOMarkAbsent(a6)
	move.l	a3,a1
	CALLEXEC CloseLibrary
mav_done:
	movem.l	(sp)+,d0-d2/a0-a3/a6
	rts

;===========================================================
; UnregisterViaPtable - on a voluntary exit (ACTION_DIE accepted),
; clear this handler's mounted overlay in partition.resource so the
; entry returns to published-only and the partition is the automount's
; again. The library side only attempts the resource lock, so a
; ptable-driven teardown (which frees the entry itself) is skipped,
; never deadlocked. Silent no-op without ptable.library, without the
; LVO (older library), or when we never registered.
;===========================================================
UnregisterViaPtable:
	movem.l	d0-d2/a0-a3/a6,-(sp)
	bsr	_OpenPtable		;open ptable.library (ROM bootstrap if needed)
	move.l	d0,a3			;a3 = ptable.library base
	tst.l	d0
	beq.s	uvp_done
	move.l	d0,a6
	cmp.w	#-_LVOUnregisterPartition,16(a6)	;LIB_NegSize covers the LVO?
	blo.s	uvp_close
	move.l	DeviceNode(a4),d0
	beq.s	uvp_close		;no node -> nothing registered
	move.l	d0,a2			;devNode (the registrant identity)
	move.l	DevName(a4),a1
	move.l	UnitNumber(a4),d0
	move.l	RegStart(a4),d1		;the start it was registered with
	jsr	_LVOUnregisterPartition(a6)
uvp_close:
	move.l	a3,a1
	CALLEXEC CloseLibrary
uvp_done:
	movem.l	(sp)+,d0-d2/a0-a3/a6
	rts

;===========================================================
; FatFsType - a0 = name of the mounted volume's FAT from FATType, 0 when
; it is not decided. Clobbers d0.
;===========================================================
FatFsType:
	move.w	FATType(a4),d0
	bpl.s	ffs_pos
	not.w	d0			;-1 FAT32, -2 exFAT
	addq.w	#2,d0
	bra.s	ffs_pick
ffs_pos:
	cmp.w	#1,d0
	bhi.s	ffs_none		;2 = not decided yet
ffs_pick:
	mulu.w	#6,d0			;0 FAT12, 1 FAT16, 2 FAT32, 3 exFAT
	lea	ffs_names(pc),a0
	add.w	d0,a0
	rts
ffs_none:
	sub.l	a0,a0
	rts
ffs_names:
	dc.b	"FAT12",0,"FAT16",0,"FAT32",0,"exFAT",0
	even

;===========================================================
; FsTypeViaPtable - record a0 = filesystem name (0 = no volume) on the
; row this handler registered. Like UnregisterViaPtable: silent no-op
; without ptable.library, without the LVO (older library), or when we
; never registered. Preserves all registers.
;===========================================================
FsTypeViaPtable:
	movem.l	d0-d2/a0-a3/a6,-(sp)
	move.l	a0,d2			;d2 = name
	bsr	_OpenPtable		;open ptable.library (ROM bootstrap if needed)
	move.l	d0,a3			;a3 = ptable.library base
	tst.l	d0
	beq.s	ftv_done
	move.l	d0,a6
	cmp.w	#-_LVOSetPartitionFs,16(a6)	;LIB_NegSize covers the LVO?
	blo.s	ftv_close
	move.l	DeviceNode(a4),d0
	beq.s	ftv_close		;no node -> nothing registered
	move.l	d0,a2			;devNode (the registrant identity)
	move.l	DevName(a4),a1
	move.l	UnitNumber(a4),d0
	move.l	RegStart(a4),d1		;the start it was registered with
	move.l	d2,a0
	jsr	_LVOSetPartitionFs(a6)
ftv_close:
	move.l	a3,a1
	CALLEXEC CloseLibrary
ftv_done:
	movem.l	(sp)+,d0-d2/a0-a3/a6
	rts

;===========================================================
; _OpenPtable - OpenLibrary("ptable.library", v2); if not open,
; FindResident + InitResident it from ROM and retry.
; In : a4 = handler base (CALLEXEC reads ExecBase from it)
; Out: d0 = ptable.library base, or 0 if unavailable.
; Trashes d0/d1/a0/a1/a6.
;===========================================================
_OpenPtable:
	moveq.l	#2,d0
	lea	PtableLibName(pc),a1
	CALLEXEC OpenLibrary
	tst.l	d0
	bne.s	_op_ret			;already open
	lea	PtableLibName(pc),a1
	CALLEXEC FindResident
	tst.l	d0
	beq.s	_op_ret			;not in ROM -> d0 = 0
	move.l	d0,a1
	sub.l	a0,a0			;segList = none
	moveq.l	#0,d1
	CALLEXEC InitResident
	moveq.l	#2,d0
	lea	PtableLibName(pc),a1
	CALLEXEC OpenLibrary
_op_ret:
	tst.l	d0			;OpenLibrary answers in d0, not in the CCR
	rts

PtableLibName:
	dc.b	"ptable.library",0
PartResName2:
	dc.b	"partition.resource",0
	even

;--- read disk layout --------------------------------------
; -> flags: Bit..
;	0 = disk inserted
;	1 = disk writable
;	2 = disk readable
;	3 = boot block OK

GetDiskParams:
	link.w	a5,#0			;no stack locals
	movem.l	d2-d7/a2,-(sp)
	clr.w	SeekCount(a4)

;- - general check - - - - - - - - - - - - - - - - - - - - -

	clr.b	SearchCount(a4)
	bsr	FreeFATBuf
	;Clear partition-state before probing, so a failed or partial
	;detection cannot leak stale FirstBlock/TotalBlocks/PartitionNum
	;/FATType values from a previous successful mount into gdp_ndos
	;(which reads them) or into the next probe cycle.
	ZCLRL_INIT d0
	ZCLRL	FirstBlock(a4),d0
	ZCLRL	TotalBlocks(a4),d0
	ZCLRL	HiddenBlocks(a4),d0
	ZCLRW	PartitionNum(a4),d0
	ZCLRW	FATType(a4),d0
	bsr	DiskStatus
	move.w	d0,d3
	beq.w	gdp_none		;no disk

	bsr	DiskGeometry
	bsr	ReportGeometry		;for FDA: temporarily mount whole disk
	bsr	CacheSet
	bsr	DiskChangeNum
	bsr	DiskClear
	addq.b	#1,SearchCount(a4)
	addq.b	#1,NoRequest(a4)	;dont report even "no disk"
	move.l	FirstBlock(a4),d0
	bsr	Test64			;for manually defined partition
	moveq.l	#0,d0
	bsr	ReadSingle
	subq.b	#1,NoRequest(a4)
	tst.l	d0
	bne.s	gdp_mbr

	cmp.b	#TDERR_DISKCHANGED,LastReadError(a4)
	bne.w	gdp_bad

	moveq.l	#0,d3
	bra.w	gdp_none
gdp_mbr:
	move.l	d0,a0			;&Block #0
	or.w	#4,d3			;"low level format OK"
	move.w	#2,FATType(a4)		;for AutoLayout()
	move.l	(a0),d0
	cmp.l	#"FAKE",d0		;manually defined partition..
	beq.w	gdp_fake		;..for testing

	cmp.w	#$55AA,510(a0)
	bne.s	gdp_foreign		;no magic #??

	cmp.l	#"RDSK",d0		;Amiga partition info inside..
	beq.s	gdp_foreign		;..first 256 bytes

	and.l	#$ffffff00,d0		;mask out low byte (filesystem type DOS\<type>)
	cmp.l	#"DOS"<<8,d0		;check if first 3 bytes are "DOS"
	beq.s	gdp_foreign		;an FFS media or something

	cmp.l	#"PFS"<<8,d0
	beq.s	gdp_foreign		;PFS media

	cmp.l	#"SFS"<<8,d0
	bne.s	gdp_notforeign		;not a known foreign format

gdp_foreign:
	;Foreign disk format detected (RDB, PFS, SFS, FFS, or no MBR signature)
	;For partition 1: show NDOS (disk present but wrong format)
	;For partition 2+: show ID_NONE (partition doesn't exist)
	cmp.b	#2,PartitionSelector(a4)
	bcc.w	gdp_none		;partition 2+ -> "No Disk"
	bra.w	gdp_ndos		;partition 0/1 -> "Uninitialized"

gdp_notforeign:

	clr.w	PartitionNum(a4)
	bsr	IsBootBlock
	tst.w	d0
	beq.s	gdp_chkpart		;no boot block -> try partition table
	bra.w	gdp_bootfound		;unpartitioned volume
gdp_chkpart:

	tst.b	SearchMode(a4)
	bne.w	gdp_ndos		;set manually, dont search

;- - delegate partition lookup to ptable.library + resource -
	bsr	ScanViaPtable		;d0 = 1 found -> FirstBlock/TotalBlocks set
	tst.l	d0
	beq.w	gdp_none
	move.l	FirstBlock(a4),d0
	add.l	TotalBlocks(a4),d0
	subq.l	#1,d0
	bsr	Test64
	tst.l	d0
	beq.w	gdp_none		;partition exceeds 4 Gbyte

gdp_readboot:				;read the selected partition's boot block
	addq.b	#1,SearchCount(a4)
	moveq.l	#0,d0
	bsr	ReadSingle		;read Boot block
	tst.l	d0
	beq.w	gdp_ndos

	move.l	d0,a0			;&Block #0 of partition
	cmp.w	#$55AA,510(a0)
	bne.w	gdp_ndos		;Boot block invalid

	bsr	IsBootBlock
	tst.w	d0
	beq.w	gdp_ndos		;unknown disk type

;- - evaluate Boot block - - - - - - - - - - - - - - - - - -

gdp_bootfound:
	cmp.b	#'E',3(a0)
	bne	gdp_notexfat
	cmp.l	#"XFAT",4(a0)
	bne	gdp_notexfat
	btst	#6,CmdFlags(a4)		;word bit 14 = "e" option
	beq	gdp_ndos		;exFAT is off
	cmp.b	#1,105(a0)
	bne	gdp_ndos		;only revision 1.xx is known
	or.w	#8,d3			;"Boot block OK"
	bra	gdp_exfat
gdp_notexfat:
	or.w	#8,d3			;"Boot block OK"
	lea	11(a0),a1

	move.b	(a1)+,d2
	rol.w	#8,d2
	move.b	(a1)+,d2
	rol.w	#8,d2			;logische Block size

	move.b	(a1)+,BlocksPerCluster(a4)
	moveq.l	#0,d0
	move.b	BlocksPerCluster(a4),d0
	move.l	d0,ClusterBlocks(a4)

	move.b	(a1)+,FATStartBlock+1(a4)
	move.b	(a1)+,FATStartBlock(a4)
	moveq.l	#0,d0
	move.w	FATStartBlock(a4),d0
	move.l	d0,FATStartL(a4)

	move.b	(a1)+,NumFATCopies(a4)

	move.b	(a1)+,RootDirEntries+1(a4)
	move.b	(a1)+,RootDirEntries(a4)

	move.b	(a1)+,TotalBlocks+3(a4)
	move.b	(a1)+,TotalBlocks+2(a4)
	clr.w	TotalBlocks(a4)		;if < 64K
	clr.l	HiddenBlocks(a4)

	lea	22(a0),a1

	move.b	(a1)+,BlocksPerFAT+3(a4)
	move.b	(a1)+,BlocksPerFAT+2(a4)
	clr.w	BlocksPerFAT(a4)	;FAT12 and FAT16

	move.b	(a1)+,BlocksPerTrack+1(a4)
	move.b	(a1)+,BlocksPerTrack(a4)

	move.b	(a1)+,Surfaces+1(a4)
	move.b	(a1)+,Surfaces(a4)

	tst.l	TotalBlocks(a4)
	bne.s	gdp_2

	MoveLE32_BE HiddenBlocks,d0

	MoveLE32_BE TotalBlocks,d0	;if >= 64K
gdp_2:
	bsr	PublishViaPtable	;FirstBlock/TotalBlocks final: register volume
	tst.w	RootDirEntries(a4)
	bne.s	gdp_3

	MoveLE32_BE BlocksPerFAT,d0	;FAT32

	lea	44(a0),a1

	MoveLE32_BE RootCluster,d0

	move.b	(a1)+,FSInfoBlock+3(a4)
	move.b	(a1)+,FSInfoBlock+2(a4)
	clr.w	FSInfoBlock(a4)

	lea	67(a0),a1
	bra.s	gdp_4
gdp_3:
	clr.l	RootCluster(a4)		;FAT12 and FAT16
	clr.l	FSInfoBlock(a4)
	lea	39(a0),a1
gdp_4:
	MoveLE32_BE SerialNum,d0

gdp_bsize:
	cmp.w	BlockSize(a4),d2
	beq.s	gdp_5			;keep Block size or..

	move.w	d2,d0
	bsr	RescaleFirst		;FirstBlock in the new block size
	beq	gdp_ndos		;volume not on a block boundary
	bsr	CacheFree
	move.w	d2,BlockSize(a4)
	bsr	SetIntParams
	bsr	CacheSet		;..switch to new
gdp_5:
	bsr	CacheResize		;obey NumFATCopies
	moveq.l	#0,d0
	move.l	ClusterBlocks(a4),d0
	subq.l	#1,d0
	move.l	d0,ClusterBlockMask(a4)
	addq.l	#1,d0
	LOG2
	move.w	d0,ClusterShift(a4)
	moveq.l	#0,d1
	move.w	BlockSize(a4),d1
	lsl.l	d0,d1
	move.l	d1,ClusterSize(a4)
	subq.l	#1,d1
	move.l	d1,ClusterMask(a4)	;optimize

	moveq.l	#0,d0
	move.b	NumFATCopies(a4),d0
	move.l	BlocksPerFAT(a4),d1
	UMUL32
	moveq.l	#0,d1
	move.l	FATStartL(a4),d1
	add.l	d0,d1			;first Block # after FATs
	move.l	d1,RootStartBlock(a4)
	cmp.w	#-2,FATType(a4)
	beq	gdp_ok			;exFAT: data area and limits already set

	moveq.l	#0,d0
	move.w	RootDirEntries(a4),d0
	lsl.l	#5,d0			;*= MSDE_Sizeof
	add.l	BlockMask(a4),d0
	move.w	BlockShift(a4),d1
	lsr.l	d1,d0			;/= BlockSize
	add.l	RootStartBlock(a4),d0
	move.l	d0,RootDirEnd(a4)	;start of data area
	neg.l	d0
	add.l	TotalBlocks(a4),d0	;# blocks in data area
	moveq.l	#0,d1
	move.b	BlocksPerCluster(a4),d1
	subq.b	#1,d1
	and.w	d0,d1
	move.w	d1,ClusterSniff(a4)	;unused (?) rest of partition
	move.w	ClusterShift(a4),d1
	lsr.l	d1,d0			;# Cluster
	addq.l	#2-1,d0			;1. Cluster has # 2
	move.l	d0,LastCluster(a4)

	move.w	#-1,FATType(a4)
	tst.w	RootDirEntries(a4)
	beq.s	gdp_ok			;FAT32

	cmp.w	#MINCLUSTERS16+1,d0
	scc	d0
	and.w	#1,d0
	move.w	d0,FATType(a4)

	moveq.l	#9,d0
	mulu.w	Surfaces(a4),d0
	move.l	TotalBlocks(a4),d1
	divu.w	d0,d1
	move.l	DiskRequest(a4),a0
	cmp.w	#40,d1
	bhi.s	gdp_6

	bset	#7,IO_Flags(a0)		;double step mode @ 40 tracks
	bra.s	gdp_ok
gdp_6:
	and.b	#$7f,IO_Flags(a0)
gdp_ok:
	move.l	FirstBlock(a4),d0
	add.l	TotalBlocks(a4),d0
	subq.l	#1,d0
	bsr	Test64			;safety for manually defined partition
	btst	#2,CmdFlags(a4)
	beq.s	gdp_7				;in direct SCSI mode..

	moveq.l	#0,d0
	not.w	d0
	move.w	BlockShift(a4),d1
	lsl.l	d1,d0
	cmp.l	EnvecBuf+DE_MaxTransfer(a4),d0
	bcc.s	gdp_7

	move.l	d0,EnvecBuf+DE_MaxTransfer(a4)	;..observe Read10 limit
gdp_7:
	move.l	DosType(a4),DiskType(a4) ;eg. `FAT\0`
	bsr	FatFsType
	bsr	FsTypeViaPtable		;tell ptable which FAT this volume is
	bsr	ReportGeometry
gdp_end:
	bsr	DoTimer
	move.w	d3,d0
	ext.l	d0
	movem.l	(sp)+,d2-d7/a2
	unlk	a5
	rts

gdp_none:
	moveq.l	#ID_NONE,d0
	bra.s	gdp_error

gdp_ndos:				;readable but incomprehensible
	bsr	ReportGeometry
	bsr	AutoLayout
	move.l	FirstBlock(a4),d0
	add.l	TotalBlocks(a4),d0
	subq.l	#1,d0
	bsr	Test64			;safety for manually defined partition
	move.l	#ID_NDOS,d0
	bra.s	gdp_error

gdp_bad:				;unreadable
	bsr	ReportGeometry
	move.l	#ID_BAD,d0
gdp_error:
	move.l	d0,DiskType(a4)
	bsr	CacheFree
	bra.s	gdp_end

gdp_fake:
	addq.l	#6,a0
	move.w	(a0)+,FATType(a4)
	move.l	(a0)+,d0
	lsr.l	#2,d0
	move.l	d0,EnvecBuf+DE_SizeBlock(a4)
	move.l	(a0)+,EnvecBuf+DE_BlocksPerTrack(a4)
	move.l	(a0)+,EnvecBuf+DE_Surfaces(a4)
	move.l	(a0)+,EnvecBuf+DE_LowCyl(a4)
	move.l	(a0),EnvecBuf+DE_HighCyl(a4)
	bset	#7,SearchMode(a4)
	bsr	DiskGeometry
	bclr	#7,SearchMode(a4)
	bra.s	gdp_ndos

;- - exFAT boot sector - - - - - - - - - - - - - - - - - - -
; Maps the boot fields onto the FAT32 variables and rejoins at gdp_5.
; The first cluster has # 2 like in FAT32; RootDirEnd is the start of
; the cluster heap, so Cluster2Block works unchanged.

gdp_exfat:
	clr.w	ExActiveFat(a4)
	moveq.l	#0,d1
	move.b	108(a0),d1
	moveq.l	#1,d2
	lsl.w	d1,d2			;logical Block size
	move.b	109(a0),d1
	moveq.l	#1,d0
	lsl.l	d1,d0			;1 .. 65536 blocks/cluster
	move.l	d0,ClusterBlocks(a4)
	move.b	#1,NumFATCopies(a4)	;only the active FAT is used
	clr.w	RootDirEntries(a4)
	clr.l	HiddenBlocks(a4)
	clr.l	FSInfoBlock(a4)
	move.w	#-2,FATType(a4)

	move.l	80(a0),d0		;FatOffset
	ReverseL d0
	move.l	84(a0),d1		;FatLength
	ReverseL d1
	move.l	d1,BlocksPerFAT(a4)
	cmp.b	#2,110(a0)
	bne	gdp_ex1
	btst	#0,106(a0)
	beq	gdp_ex1
	add.l	d1,d0			;TexFAT: 2. FAT is the active one
	addq.w	#1,ExActiveFat(a4)
gdp_ex1:
	move.l	d0,FATStartL(a4)

	move.l	76(a0),d0		;VolumeLength, high longword..
	bne	gdp_ndos		;..must be 0
	move.l	72(a0),d0
	ReverseL d0
	move.l	d0,TotalBlocks(a4)
	move.l	88(a0),d0		;ClusterHeapOffset
	ReverseL d0
	cmp.l	TotalBlocks(a4),d0
	bcc	gdp_ndos
	move.l	d0,RootDirEnd(a4)
	move.l	92(a0),d0		;ClusterCount
	ReverseL d0
	addq.l	#1,d0
	move.l	d0,LastCluster(a4)	;1. cluster has # 2
	move.l	96(a0),d1		;FirstClusterOfRootDirectory
	ReverseL d1
	move.l	d1,RootCluster(a4)
	subq.l	#2,d1
	cmp.l	d0,d1
	bcc	gdp_ndos		;outside the cluster heap
	move.l	100(a0),d0		;VolumeSerialNumber
	ReverseL d0
	move.l	d0,SerialNum(a4)
	bsr	PublishViaPtable
	bra	gdp_bsize

;--- lay out an emty disk ----------------------------------

AutoLayout:
	movem.l	d2-d3,-(sp)
	move.l	TotalBlocks(a4),d2	;# blocks
	move.w	FATType(a4),d0
	bmi.s	alo_fat32		;preset by partition table
	beq.s	alo_fat12

	subq.w	#1,d0
	beq.s	alo_fat16

;- - autoselect FAT type - - - - - - - - - - - - - - - - - -

	cmp.l	#MINCLUSTERS32*32,d2
	bcc.s	alo_fat32		;>= 1 Gbyte

	cmp.l	#MINCLUSTERS16*8,d2
	bcc.s	alo_fat16		;>= 16 Mbyte

;- - FAT12  - - - - - - - - - - - - - - - - - - - - - - - -

alo_fat12:
	cmp.l	#MINCLUSTERS16*64,d2
	bcc.s	alo_fat16		;too big for standard FAT12

	clr.w	FATType(a4)		;"FAT12"
	cmp.l	#2880,d2
	beq.s	alo_hdfloppy
	bcs.s	alo_ddfloppy

	moveq.l	#1,d1			;"large" FAT12 for CompactFlash
alo_12loop:
	add.l	d1,d1
	lsr.l	#1,d2
	cmp.l	#MINCLUSTERS16,d2
	bcc.s	alo_12loop		;find a suitable Cluster size

	moveq.l	#32,d3			;32 root dir blocks
	bra.s	alo_12done

alo_hdfloppy:
	moveq.l	#1,d1			;HD Floppy: 1 Block/Cluster..
	moveq.l	#14,d3			;..and 14 root dir blocks
	bra.s	alo_12done
alo_ddfloppy:
	moveq.l	#2,d1			;DD Floppy: 2 blocks/Cluster
	lsr.l	#1,d2			;# Cluster
	moveq.l	#7,d3			;7 root dir blocks
alo_12done:
	move.l	d2,d0
	add.l	d2,d2
	add.l	d0,d2			;Nibbles per 12bit FAT
	bra.s	alo_fatsize

;- - FAT16  - - - - - - - - - - - - - - - - - - - - - - - -

alo_fat16:
	move.w	#1,FATType(a4)		;"FAT16"
	moveq.l	#1,d1
alo_cloop:
	lsl.w	#1,d1			;Cluster size and..
	lsr.l	#1,d2			;..# Clusters
	cmp.l	#MINCLUSTERS32,d2
	bcc.s	alo_cloop

	lsl.l	#2,d2			;Nibbles per 16bit FAT
	moveq.l	#32,d3			;32 root dir blocks
	bra.s	alo_fatsize

;- - FAT32  - - - - - - - - - - - - - - - - - - - - - - - -

alo_fat32:
	move.w	#-1,FATType(a4)		;"FAT32"
	moveq.l	#12,d0			;log2(4096)
	sub.w	BlockShift(a4),d0
	moveq.l	#1,d1
	lsl.l	d0,d1			;# blocks for 4k standard clusters
	lsr.l	d0,d2			;# Clusters
	cmp.l	#8*1024*256+1,d2	;the sizes Windows and macOS use:
	bcs.s	alo_32			;up to 8 Gbyte: 4k Clusters

	cmp.l	#16*1024*256+1,d2
	bcs.s	alo_31			;up to 16 Gbyte: 8k Clusters

	cmp.l	#32*1024*256+1,d2
	bcs.s	alo_30			;up to 32 Gbyte: 16k Clusters

	add.l	d1,d1			;above: 32k Clusters
	lsr.l	#1,d2
alo_30:
	add.l	d1,d1
	lsr.l	#1,d2
alo_31:
	add.l	d1,d1
	lsr.l	#1,d2
alo_32:
	lsl.l	#3,d2			;Nibbles per 32bit FAT
	moveq.l	#0,d3			;no fixed size root dir

alo_fatsize:
	move.b	d1,BlocksPerCluster(a4)
	move.l	d1,ClusterBlocks(a4)
	move.b	#2,NumFATCopies(a4)
	move.l	d2,d0			;Nibbles per FAT
	moveq.l	#0,d1
	move.w	BlockSize(a4),d1
	add.l	d1,d1			;Nibbles per block
	add.l	d1,d0
	subq.l	#1,d0			;round up
	UDIVMOD32
	move.l	d0,BlocksPerFAT(a4)
	moveq.l	#1,d1			;1 (FAT12, FAT16) or..
	tst.w	FATType(a4)
	bpl.s	alo_1

	moveq.l	#32,d1			;..32 head blocks (FAT32)
alo_1:
	move.w	d1,FATStartBlock(a4)
	move.l	d1,FATStartL(a4)
	add.l	d0,d0			;blocks for 2 FAT copies
	add.l	d0,d1
	move.l	d1,RootStartBlock(a4)
	add.l	d3,d1
	move.l	d1,RootDirEnd(a4)
	movem.l	(sp)+,d2-d3
	rts

;--- externally report disk geometry -----------------------

ReportGeometry:
	movem.l	d2-d3,-(sp)
	move.w	PhysShift(a4),d3
	move.l	PhysSize(a4),d0
	lsr.l	#2,d0
	move.l	d0,EnvecBuf+DE_SizeBlock(a4)
	moveq.l	#0,d0
	move.w	Surfaces(a4),d0
	move.l	d0,EnvecBuf+DE_Surfaces(a4)
	moveq.l	#0,d2
	move.w	BlocksPerTrack(a4),d2
	lsr.l	d3,d2
	move.l	d2,EnvecBuf+DE_BlocksPerTrack(a4)
	mulu.w	d0,d2			;Sektors/Cylinder
	beq.s	rge_report		;no Guru #5
rge_again:
	move.l	FirstBlock(a4),d0
	lsr.l	d3,d0
	move.l	d2,d1
	UDIVMOD32
	tst.l	d1
	bne.s	rge_pseudo		;no whole cylinder

	move.l	d0,EnvecBuf+DE_LowCyl(a4)
	move.l	FirstBlock(a4),d0
	add.l	TotalBlocks(a4),d0
	lsr.l	d3,d0
	move.l	d2,d1
	UDIVMOD32
	tst.l	d1
	bne.s	rge_pseudo		;dito

	subq.l	#1,d0
	move.l	d0,EnvecBuf+DE_HighCyl(a4)
	bra.s	rge_report
rge_pseudo:
	moveq.l	#1,d0
	cmp.l	EnvecBuf+DE_Surfaces(a4),d0
	beq.s	rge_linear

	move.l	d0,EnvecBuf+DE_Surfaces(a4)
	move.l	EnvecBuf+DE_BlocksPerTrack(a4),d2
	bra.s	rge_again
rge_linear:
	moveq.l	#1,d2
	move.l	d2,EnvecBuf+DE_BlocksPerTrack(a4)
	bra.s	rge_again
rge_report:
	move.l	StartupMsg(a4),d0
	beq.s	rge_end

	move.l	d0,a0			;&FileSysStartupMsg
	move.l	FSSM_Environ(a0),d0
	beq.s	rge_end

	lsl.l	#2,d0
	move.l	d0,a1			;&DosEnvec
	lea	EnvecBuf(a4),a0		;updated information..
	bsr	CopyDosEnvec		;..for Format and DiskCopy
	move.l	DiskRequest(a4),a1
	move.w	#TD_PROTSTATUS,IO_Command(a1)
	bsr	SafeDoIO		;tell FDA
rge_end:
	movem.l	(sp)+,d2-d3
	rts

;*** device communication **********************************
;--- remove disk change interrupt --------------------------
; TD_REMCHANGEINT does not work!!

DiskRemChInt:
	move.l	a2,-(sp)
	lea	DiskReq2(a4),a2
	tst.l	(a2)
	beq.s	drci_end

	tst.b	PartitionSelector(a4)
	bne.s	drci_cmd

	bsr	_Forbid			;mfm/trackdisk v34 bug workaround
	move.l	(a2),a1
	bsr	MyRemove		;remove node from list..
	bsr	_Permit
	bra.s	drci_free
drci_cmd:
	move.l	(a2),a1
	move.w	#TD_REMCHANGEINT,IO_Command(a1)
	bsr	SafeDoIO
drci_free:
	move.l	(a2),a1
	bsr	FreeMsg			;..and free it
	clr.l	(a2)
drci_end:
	move.l	(sp)+,a2
	rts

;--- install disk change interrupt -------------------------
; <- struct Interrupt *ChInt;
; -> BOOL error;

DiskAddChInt:
	move.l	a2,-(sp)
	move.l	DiskRequest(a4),a2
	tst.l	DiskReq2(a4)
	beq.s	daci_new

	bsr	DiskRemChInt		;remove old interrupt first
daci_new:
	moveq.l	#IO_SimpleSizeof,d0
	move.l	ReplyPort(a4),a0
	bsr	AllocMsg		;make second disk IORequest..
	move.l	d0,DiskReq2(a4)
	beq.s	daci_error

	move.l	d0,a1
	move.l	IO_Device(a2),a6
	move.l	a6,IO_Device(a1)	;..and copy the important..
	move.l	IO_Unit(a2),IO_Unit(a1)	;..fields
	move.w	#TD_ADDCHANGEINT,IO_Command(a1)
	moveq.l	#IS_Sizeof,d0
	move.l	d0,IO_Length(a1)
	move.l	8(sp),IO_Data(a1)	;&Interrupt
	movem.l	d2-d7/a2-a5,-(sp)	;safety
	jsr	BeginIO(a6)
	movem.l	(sp)+,d2-d7/a2-a5
	moveq.l	#0,d0
daci_end:
	move.l	(sp)+,a2
	rts

daci_error:
	moveq.l	#1,d0
	bra.s	daci_end

;--- synchronous xxdisk.device access ----------------------

; -> 0 (no Disk), 1 (read only), 3 (rw)

DiskStatus:
	move.l	a2,-(sp)
	move.l	DiskRequest(a4),a2
	move.w	#TD_CHANGESTATE,IO_Command(a2)
	move.l	a2,a1
	bsr	SafeDoIO
	tst.b	d0
	bne.s	dst_scsi		;no trackdisk emulation

	tst.l	IO_Actual(a2)
	bne.s	dst_none		;no Disk

	move.w	#TD_PROTSTATUS,IO_Command(a2)
	move.l	a2,a1
	bsr	SafeDoIO
	tst.l	IO_Actual(a2)
	bne.s	dst_prot		;Disk read only
	bra.s	dst_ok
dst_scsi:
	moveq.l	#TESTUNITREADY,d0
	moveq.l	#0,d1
	sub.l	a1,a1
	bsr	Do6byteScsi
	tst.b	d0
	beq.s	dst_ok

	bsr	DiskSense
	cmp.b	#TDERR_WRITEPROT,d0
	beq.s	dst_prot
dst_none:
	moveq.l	#0,d0
	bra.s	dst_end			;no Disk
dst_ok:
	bset	#1,PhysFlags+1(a4)	;refresh hardware state before overrides
	moveq.l	#3,d0
	moveq.l	#ID_VALIDATED,d1
	tst.w	WriteFault(a4)
	bne.s	dst_p2
	tst.w	SoftLocked(a4)
	bne.s	dst_p2			;soft write protection
	bra.s	dst_state
dst_prot:
	bclr	#1,PhysFlags+1(a4)
	moveq.l	#1,d0
dst_p2:
	moveq.l	#ID_WRITE_PROT,d1
dst_state:
	move.l	d1,DiskState(a4)
dst_end:
	move.l	(sp)+,a2
	rts

; a1 <- &IORequest

SafeDoIO:
	movem.l	d2-d7/a2-a5,-(sp)	;safety
	CALLEXEC DoIO
	movem.l	(sp)+,d2-d7/a2-a5
	rts

;-- ProbeTD64: some drivers accept NSCMD_TD_READ64 but do not advertise it
;   via NSCMD_DEVICEQUERY. When a >4GB device has not flagged TD64, try a
;   single NSCMD_TD_READ64 read of block 0; if the device accepts it,
;   mark TD64 available so the >4GB path uses it instead of falling back
;   to HD_SCSICMD (which IDE rejects).
;   Preserves d2 (the command being built in DiskGeometry) and a4.
ProbeTD64:
	movem.l	d0-d1/a0-a2/a6,-(sp)
	move.l	#512,d0
	move.l	#MEMF_PUBLIC,d1
	CALLEXEC AllocMem
	tst.l	d0
	beq.s	ptd_done		;no mem -> leave TD64 bit clear
	move.l	d0,a2			;a2 = scratch buffer
	move.l	DiskRequest(a4),a1
	move.w	#NSCMD_TD_READ64,IO_Command(a1)
	ZCLRL_INIT d0
	ZCLRB	IO_Error(a1),d0
	ZCLRL	IO_Actual(a1),d0	;high 32 bits = 0
	ZCLRL	IO_Offset(a1),d0	;low  32 bits = 0 (block 0)
	move.l	#512,IO_Length(a1)
	move.l	a2,IO_Data(a1)
	bsr	SafeDoIO		;a1 = IO request
	move.l	DiskRequest(a4),a1
	tst.b	IO_Error(a1)
	bne.s	ptd_free		;rejected -> not supported
	or.w	#2,CmdFlags(a4)		;accepted -> TD64 available
ptd_free:
	move.l	a2,a1
	move.l	#512,d0
	CALLEXEC FreeMem
ptd_done:
	movem.l	(sp)+,d0-d1/a0-a2/a6
	rts

DiskChangeNum:
	btst	#0,CmdFlags+1(a4)
	beq.s	dcn_end			;ETD commands unavailable

	move.l	a2,-(sp)
	move.l	DiskRequest(a4),a2
	move.w	#TD_CHANGENUM,IO_Command(a2)
	move.l	a2,a1
	bsr	SafeDoIO
	move.l	IO_Actual(a2),d0
	move.l	d0,IO_ChangeNum(a2)
	move.l	(sp)+,a2
dcn_end:
	rts

DiskMotorOff:
	move.l	DiskRequest(a4),a1
	move.w	#TD_MOTOR,IO_Command(a1)
	clr.l	IO_Length(a1)
	bra.w	SafeDoIO

DiskClear:
	move.l	DiskRequest(a4),a1
	move.w	#CMD_CLEAR,IO_Command(a1)
	bra.w	SafeDoIO

DiskUpdate:
	bsr	CheckWriteMedia
	bne.s	du_stale
	btst	#3,CmdFlags+1(a4)
	beq.s	du_ok			;unsupported, omit

	move.l	DiskRequest(a4),a1
	move.w	UpdateCmd(a4),IO_Command(a1)
	bsr	SafeDoIO
	bsr	CheckMedia
	bne.s	du_stale
	bsr	DiskSense
	cmp.b	#45,d0
	beq.s	du_off

	cmp.b	#IOERR_NOCMD,d0
	bne.s	du_end
du_off:
	and.w	#~8,CmdFlags(a4)
du_ok:
	tst.w	DirtyReady(a4)
	beq.s	du_supported
	tst.w	DirtyIO(a4)
	bne.s	du_required
	tst.w	DirtyCycle(a4)
	beq.s	du_supported
du_required:
	btst	#3,CmdFlags+1(a4)
	bne.s	du_supported
	moveq.l	#IOERR_NOCMD,d0
	bsr	LatchWriteFault
	rts
du_supported:
	moveq.l	#0,d0
du_end:
	tst.l	d0
	beq.s	du_return
	bsr	LatchWriteFault
du_return:
	rts
du_stale:
	bsr	LatchWriteFault
	moveq.l	#TDERR_DISKCHANGED,d0
	rts

; d0 <- opcode, d1 <- length of the reply, a1 <- &reply or 0;
; d0 -> IO_Error

Do6byteScsi:
	lea	SCSIStruct(a4),a0
	move.l	a1,(a0)+		;SCSI_Data
	move.l	d1,(a0)+		;SCSI_Length
	clr.l	(a0)+			;SCSI_Actual
	lea	SCSICmdLine(a4),a1
	move.l	a1,(a0)+		;SCSI_Command
	move.w	#6,(a0)+		;SCSI_CmdLength
	clr.w	(a0)+			;SCSI_CmdActual
	move.w	#SCSIF_READ<<8,(a0)+	;SCSI_Flags, SCSI_Status
	clr.l	(a0)+			;SCSI_SenseData
	clr.l	(a0)			;SCSI_SenseLength, _SenseActual
	move.b	d0,(a1)+		;the command line
	clr.b	(a1)+
	clr.w	(a1)+
	move.b	d1,(a1)+
	clr.b	(a1)
	move.l	DiskRequest(a4),a1
	move.w	#HD_SCSICMD,IO_Command(a1)
	moveq.l	#SCSI_Sizeof,d0
	move.l	d0,IO_Length(a1)
	lea	SCSIStruct(a4),a0
	move.l	a0,IO_Data(a1)
	bra	SafeDoIO

DiskSense:
	move.l	d2,-(sp)
	moveq.l	#0,d2
	move.b	d0,d2
	cmp.b	#45,d2
	bne.s	ds_end			;pass on other errors

	moveq.l	#REQUESTSENSE,d0
	moveq.l	#0,d1
	not.b	d1
	lea	SenseBuffer(a4),a1
	bsr	Do6byteScsi
	tst.b	d0
	bne.s	ds_end			;no sense data

	moveq.l	#$0f,d0
	and.b	SenseBuffer+2(a4),d0	;Sense-Key
	beq.s	ds_end			;everything OK??

	cmp.b	#$01,d0
	beq.s	ds_ok			;recovered error

	move.b	SenseBuffer+12(a4),d0	;Sense-Code
	lea	ds_tab(pc),a0
ds_loop:
	move.w	(a0)+,d1
	beq.s	ds_end			;Code unknown

	cmp.b	d0,d1
	bne.s	ds_loop

	lsr.w	#8,d1
	move.b	d1,d2			;the corresponding Amiga error code
ds_end:
	move.l	d2,d0
	move.l	(sp)+,d2
	rts

ds_ok:
	moveq.l	#0,d2
	bra.s	ds_end

ds_tab:
	dc.b	TDERR_DRIVEINUSE, $04 	;not ready
	dc.b	TDERR_NOSECHDR,	  $11 	;read error
	dc.b	IOERR_NOCMD,	  $20 	;unsupported
	dc.b	IOERR_BADLENGTH,  $21 	;invalid block adress
	dc.b	IOERR_NOCMD,	  $22 	;unknown function
	dc.b	IOERR_BADLENGTH,  $24 	;wrong parameter(s)
	dc.b	TDERR_WRITEPROT,  $27 	;read only
	dc.b	TDERR_DISKCHANGED,$28 	;disk changed
	dc.b	TDERR_DISKCHANGED,$3a 	;no Disk
	dc.b	0, 0

DiskGeometry:
	movem.l	d2-d4/a2,-(sp)
	sub.l	a2,a2			;no unmotivated FreeMem() below

;- - query .device - - - - - - - - - - - - - - - - - - - - -

	tst.b	SearchMode(a4)
	bne.w	dge_mountlist		;use manual settings..

	clr.l	EnvecBuf+DE_LowCyl(a4)	;..or scan automatically

	moveq.l	#DG_Sizeof,d0
	move.l	#MEMF_PUBLIC+MEMF_CLEAR,d1
	CALLEXEC AllocMem
	move.l	d0,a2			;&DriveGeometry
	tst.l	d0
	beq.s	dge_fallback

	move.l	DiskRequest(a4),a1
	move.w	#TD_GETGEOMETRY,IO_Command(a1)
	move.l	a2,IO_Data(a1)
	moveq.l	#DG_Sizeof,d0
	move.l	d0,IO_Length(a1)
	bsr	SafeDoIO
	tst.b	d0
	bne.s	dge_fallback		;device stays silent..

	move.l	DG_BufMemType(a2),BufMemType(a4) ;..or knows all better
	move.l	DG_SectorSize(a2),d3
	move.l	DG_Cylinders(a2),d2
	beq.s	dge_linear

	move.l	DG_Heads(a2),d1
	beq.s	dge_planar

	move.l	DG_TrackSectors(a2),d0
	bne.w	dge_dok
dge_planar:
	move.l	DG_CylSectors(a2),d0
	bne.s	dge_pok
dge_linear:
	move.l	DG_TotalSectors(a2),d2
	beq.s	dge_fallback		;whats all this then??

	moveq.l	#1,d0
dge_pok:
	moveq.l	#1,d1
	bra.w	dge_dok

;- - special case messydisk.device - - - - - - - - - - - - -

dge_fallback:
	tst.b	PartitionSelector(a4)
	bne.s	dge_readcapacity	;for floppies..

	move.l	DiskRequest(a4),a1
	move.w	#TD_GETDRIVETYPE,IO_Command(a1)
	bsr	SafeDoIO
	tst.b	d0
	bne.w	dge_mountlist		;..if no doubt..

	move.l	DiskRequest(a4),a1
	moveq.l	#9,d0
	moveq.l	#2,d1
	moveq.l	#40,d2
	move.l	IO_Actual(a1),d3
	subq.l	#2,d3
	beq.s	dge_floppy		;5 1/4", 40 tracks

	moveq.l	#80,d2
	subq.l	#1,d3
	bne.s	dge_floppy		;3 1/2", DD or unknown type

	moveq.l	#18,d0			;3 1/2", HD
dge_floppy:
	move.l	#512,d3			;..use default values
	bra.s	dge_dok

;- - information per SCSI  - - - - - - - - - - - - - - - - -

dge_readcapacity:
	move.l	DiskRequest(a4),a1
	move.w	#HD_SCSICMD,IO_Command(a1)
	lea	SCSIStruct(a4),a0
	move.l	a0,IO_Data(a1)
	moveq.l	#SCSI_Sizeof,d0
	move.l	d0,IO_Length(a1)
	lea	SenseBuffer(a4),a1
	move.l	a1,(a0)+		;SCSI_Data
	moveq.l	#8,d0
	move.l	d0,(a0)+		;SCSI_Length
	clr.l	(a0)+			;SCSI_Actual
	lea	SCSICmdLine(a4),a1
	move.l	a1,(a0)+		;SCSI_Command
	move.w	#10,(a0)+		;SCSI_CmdLength
	clr.w	(a0)+			;SCSI_CmdActual
	move.w	#SCSIF_READ<<8,(a0)+	;SCSI_Flags, SCSI_Status
	clr.l	(a0)+			;SCSI_SenseData
	clr.l	(a0)			;SCSI_SenseLength, SCSI_SenseActual
	move.w	#READCAPACITY<<8,(a1)+	;the command line
	clr.l	(a1)+
	clr.l	(a1)
	move.l	DiskRequest(a4),a1
	bsr	SafeDoIO
	tst.b	d0
	bne.s	dge_mountlist

	move.l	SenseBuffer+4(a4),d3
	move.l	SenseBuffer(a4),d0
	addq.l	#1,d0
	move.l	d0,d2
	moveq.l	#1,d1
	moveq.l	#1,d0
	bra.s	dge_dok

;- - last resort: MountList  - - - - - - - - - - - - - - - -

dge_mountlist:
	move.l	EnvecBuf+DE_SizeBlock(a4),d3
	lsl.l	#2,d3
	move.l	EnvecBuf+DE_HighCyl(a4),d2
	addq.l	#1,d2
	move.l	EnvecBuf+DE_Surfaces(a4),d1
	bne.s	dge_m1

	moveq.l	#2,d1
dge_m1:
	move.l	EnvecBuf+DE_BlocksPerTrack(a4),d0
	bne.s	dge_dok

	moveq.l	#9,d0

;- - fill in geometry table  - - - - - - - - - - - - - - - -

dge_dok:
	move.l	#512,d4			;default logical block size
	move.w	d4,BlockSize(a4)
	cmp.l	d4,d3
	bcc.s	dge_1

	move.l	d4,d3
dge_1:
	move.l	d3,PhysSize(a4)
	bsr	SetIntParams
	move.w	PhysShift(a4),d4
	move.l	d2,Cylinders(a4)
	move.w	d1,Surfaces(a4)
	lsl.l	d4,d0
	move.w	d0,BlocksPerTrack(a4)
	lsr.l	d4,d0
	UMUL32
	move.l	d0,CylSectors(a4)
	move.l	d0,d3
	move.l	EnvecBuf+DE_LowCyl(a4),d1
	UMUL32
	lsl.l	d4,d0
	move.l	d0,FirstBlock(a4)
	move.l	d3,d0
	move.l	d2,d1
	UMUL32
	move.l	d0,TotalSectors(a4)
	lsl.l	d4,d0			;LastBlock + 1, see below
	move.l	d0,d1
	sub.l	FirstBlock(a4),d1
	move.l	d1,TotalBlocks(a4)
	clr.l	HiddenBlocks(a4)
	move.b	#1,NumFATCopies(a4)	;1 buffer for GetDiskParams()

;- - choose command set  - - - - - - - - - - - - - - - - - -

	move.l	#CMD_READ<<16+CMD_WRITE,d2
	move.w	#CMD_UPDATE,d3
	btst	#0,CmdFlags+1(a4)	;if supported,..
	beq.s	dge_cmd1

	move.l	#ETD_READ<<16+ETD_WRITE,d2
	move.w	#ETD_UPDATE,d3		;..ETD commands,..
dge_cmd1:
	subq.l	#1,d0
	bcs.s	dge_cmd2		;size unknown

	move.w	BlockShift(a4),d1
	rol.l	d1,d0
	and.l	BlockMask(a4),d0
	beq.s	dge_cmd2		;..and if > 4 Gbyte..

	btst	#1,CmdFlags+1(a4)
	bne.s	dge_usetd64		;..prefer TD64 commands..
	bsr	ProbeTD64		;>4GB but TD64 not advertised: try it
	btst	#1,CmdFlags+1(a4)
	beq.s	dge_cmd2		;still none -> CMD/ETD (Test64 -> SCSI)
dge_usetd64:
	move.l	#NSCMD_TD_READ64<<16+NSCMD_TD_WRITE64,d2
dge_cmd2:
	move.l	d2,ReadCmd(a4)
	move.w	d3,UpdateCmd(a4)	;..when possible

	move.l	a2,d0
	beq.s	dge_end

	moveq.l	#DG_Sizeof,d0
	move.l	a2,a1
	CALLEXEC FreeMem
dge_end:
	movem.l	(sp)+,d2-d4/a2
	rts

;*** search or create an Object ****************************
;--- search or create an XLock for Object ------------------
; <- struct XLock *base dir, struct ExtMSDirEntry *msde, LONG access mode;
; -> struct XLock *xn;

xLock:
	link.w	a5,#-4
	move.l	a2,-(sp)
	move.l	VolumeNode(a4),a2
	add.w	#XDOL_XLockList,a2
	move.l	12(a5),a0		;&ExtMSDirEntry
	moveq.l	#EXCLUSIVE_LOCK,d0
	cmp.l	16(a5),d0
	bne.s	xlo_shared

	moveq.l	#$18,d0
	and.b	MSDE_Flags(a0),d0	;for dirs..
	beq.s	xlo_loop
xlo_shared:
	moveq.l	#SHARED_LOCK,d0
	move.l	d0,16(a5)		;..no exclusive access
xlo_loop:
	move.l	(a2),a2			;&next XLock
	tst.l	(a2)
	beq.s	xlo_new			;list end, create

	move.l	XL_Key(a2),d0
	cmp.l	XMSDE_Key(a0),d0
	bne.s	xlo_1

	move.w	XL_Offset(a2),d0
	cmp.w	XMSDE_Offset(a0),d0
	beq.s	xlo_found		;XLock already present
xlo_1:
	move.w	FATType(a4),d0
	bpl.s	xlo_2
	addq.w	#2,d0
	beq.s	xlo_loop		;exFAT dirs have no links

	move.w	XL_MSDE+MSDE_1H(a2),d0
	cmp.w	MSDE_1H(a0),d0
	bne.s	xlo_loop
xlo_2:
	move.w	XL_MSDE+MSDE_1L(a2),d0
	cmp.w	MSDE_1L(a0),d0		;multiple links..
	bne.s	xlo_loop

	moveq.l	#$18,d0
	and.b	MSDE_Flags(a0),d0	;..to same..
	beq.s	xlo_loop

	moveq.l	#$18,d0
	and.b	XL_MSDE+MSDE_Flags(a2),d0 ;..dir
	beq.s	xlo_loop
xlo_found:
	tst.w	XL_OpenCnt(a2)
	blt.s	xlo_inuse		;exclusive access on

	moveq.l	#EXCLUSIVE_LOCK,d0
	cmp.l	16(a5),d0
	beq.s	xlo_inuse		;this will only work with new XLock

	addq.w	#1,XL_OpenCnt(a2)
	move.l	a2,d0
xlo_end:
	move.l	(sp)+,a2
	unlk	a5
	rts

xlo_inuse:
	move.w	#202,ErrorNum(a4)	;"object still in use"
	moveq.l	#0,d0
	bra.s	xlo_end

xlo_nomem:
	move.w	#103,ErrorNum(a4)	;no mem
	bra.s	xlo_end

xlo_new:
	moveq.l	#XL_Sizeof/4,d0
	lsl.l	#2,d0
	moveq.l	#MEMF_PUBLIC,d1
	CALLEXEC AllocMem		;make new XLock
	tst.l	d0
	beq.s	xlo_nomem

	move.l	d0,a2
	move.l	8(a5),d0		;if present..
	beq.s	xlo_n1

	move.l	d0,a0
	bsr	ForceOpenXLock		;..open base dir as well
xlo_n1:
	move.l	d0,XL_Parent(a2)	;for base dir,..
	moveq.l	#-1,d0			;..mark exclusive or..
	cmp.l	#EXCLUSIVE_LOCK,16(a5)
	beq.s	xlo_n2

	moveq.l	#1,d0			;..1 read access
xlo_n2:
	move.w	d0,XL_OpenCnt(a2)
	clr.l	XL_FilePos(a2)		;reset append pointer
	clr.l	XL_FileChain(a2)
	clr.l	XL_FilePosHi(a2)
	move.l	12(a5),a0
	lea	XL_MSDE(a2),a1
	moveq.l	#XMSDE_FNLength+5,d0
	add.b	XMSDE_FNLength(a0),d0
	lsr.l	#2,d0			;through end of long name..
	subq.w	#1,d0
xlo_ncopy:
	move.l	(a0)+,(a1)+		;..make ExtMSDirEntry
	dbf	d0,xlo_ncopy
	cmp.w	#-2,FATType(a4)
	bne.s	xlo_n3
	move.l	12(a5),a0
	move.l	XMSDE_VDL(a0),XL_MSDE+XMSDE_VDL(a2)
	move.l	XMSDE_VDLHi(a0),XL_MSDE+XMSDE_VDLHi(a2)
	move.l	XMSDE_MMilSecs(a0),XL_MSDE+XMSDE_MMilSecs(a2)
	move.l	XMSDE_Prot(a0),XL_MSDE+XMSDE_Prot(a2)
	move.l	XMSDE_Owner(a0),XL_MSDE+XMSDE_Owner(a2)
xlo_n3:

	move.l	VolumeNode(a4),a0
	move.l	a0,XL_Volume(a2)
	add.w	#XDOL_XLockList,a0
	move.l	a2,a1
	bsr	MyAddHead
	move.l	a2,d0
	bra.w	xlo_end

;--- search Object on Disk and set XLock -------------------
; <- struct XLock *base dir, BPTR_BSTR *name,
;	ULONG access mode, struct XLock *ignore this object
;	(FORCE_MODE only);
; -> struct XLock *location;

LOB_ESC		= -34-XMSDE_Sizeof-256	;the name component holds a %
LOB_CSTR	= -32-XMSDE_Sizeof-256
LOB_MSDEBUF	= -32-XMSDE_Sizeof
LOB_NAMEBUF	= -32
LOB_NAMENEXT	= -20		;&next name component
LOB_TO		= -16		;2 times struct DiskKey
LOB_FROM	= -10
LOB_DIRBLOCK	= -4

LOB_DIRXL	= 8		;parameters
LOB_NAME	= 12
LOB_MODE	= 16		;SHARED_LOCK or EXCLUSIVE_LOCK,..
				;..Bit 31 = 0 for "create new",..
				;..Bit 30 = 0 for "ignore hit"
				;..Bit 29 = 0 for "open exclusive locks too"
				;..Bit 28 = 0 (internal) "short name already used"
LOB_IGNOREXL	= 20

LocateObj:
	link.w	a5,#LOB_ESC
	movem.l	d2-d4/a2-a3,-(sp)
	clr.l	NewObject(a4)		;second reply value
	move.l	LOB_NAME(a5),d0		;(BPTR)BSTR source
	lea	LOB_CSTR(a5),a1
	move.l	a1,LOB_NAME(a5)
	moveq.l	#0,d3			;end of the first too long component
	lsl.l	#2,d0
	beq.s	lob_nend		;no String = empty String

	move.l	d0,a0
	moveq.l	#0,d2
	move.b	(a0)+,d2		;length in bytes
lob_npart:
	moveq.l	#MAXNAMELEN,d1
lob_nchar:
	subq.w	#1,d2
	bmi.s	lob_nend		;BString ends

	move.b	(a0)+,d0
	cmp.b	#':',d0			;if present..
	beq.s	lob_ndev		;..skip device or volume name,..

	cmp.b	#'/',d0
	beq.s	lob_ndir

	subq.w	#1,d1			;limit each name component..
	bmi.s	lob_nlong		;..to length

	move.b	d0,(a1)+
	bra.s	lob_nchar
lob_nlong:
	tst.l	d3
	bne.s	lob_nchar
	move.l	a1,d3
	bra.s	lob_nchar
lob_ndir:
	cmp.l	LOB_NAME(a5),a1		;no name before it..
	beq.s	lob_nslash
	cmp.b	-1(a1),d0
	beq.s	lob_nslash		;..means the parent dir
	tst.w	d2
	beq.s	lob_nend		;skip the one that ends a name
lob_nslash:
	move.b	d0,(a1)+
	bra.s	lob_npart
lob_ndev:
	move.l	LOB_NAME(a5),a1		;..eg. Workbench-Device " ^WB^:"
	moveq.l	#0,d3
	bra.s	lob_npart
lob_nend:
	tst.l	d3
	bne	lob_toolong
	clr.b	(a1)
	move.l	LOB_DIRXL(a5),a0
	bsr	ForceOpenXLock		;open base dir..
	move.l	d0,LOB_DIRXL(a5)	;..even if it is a file
	lea	LOB_MSDEBUF(a5),a2	;optimize

;- - scan dir  - - - - - - - - - - - - - - - - - - - - - - -

lob_scandir:
	move.l	LOB_NAME(a5),a0
	tst.b	(a0)
	beq.w	lob_found		;hit

	clr.l	WantedStart(a4)		;units of an earlier name
	move.l	a0,WantedName(a4)
	tst.b	EscChar(a4)
	bne.s	lob_wanted
	clr.l	WantedName(a4)		;Control -n: a _ can be any character
lob_wanted:
	sf	LOB_ESC(a5)
lob_sesc:
	move.b	(a0)+,d0
	beq	lob_sescd
	cmp.b	#'/',d0
	beq	lob_sescd
	cmp.b	EscChar(a4),d0
	bne	lob_sesc
	st	LOB_ESC(a5)
lob_sescd:
	move.l	LOB_NAME(a5),a0
	lea	LOB_NAMEBUF(a5),a1
	bsr	MakeShortName
	move.l	a0,LOB_NAMENEXT(a5)
	moveq.l	#SHARED_LOCK,d4
	tst.b	(a0)
	bne.s	lob_sd1			;only within target dir..

	move.l	LOB_MODE(a5),d4		;..follow mode
lob_sd1:
	tst.w	d0			;allow relative paths..
	bmi.w	lob_parent		;..off files

	move.l	LOB_DIRXL(a5),a0
	moveq.l	#$18,d0
	and.b	XL_MSDE+MSDE_Flags(a0),d0
	beq.w	lob_wrongtype		;file instead of dir??

	bsr	DirBlock
	move.l	d0,LOB_DIRBLOCK(a5)	;start of dir
	move.l	d0,LOB_FROM(a5)
	clr.w	LOB_FROM+4(a5)
	move.l	d0,LOB_TO(a5)
	clr.w	LOB_TO+4(a5)
	cmp.w	#-2,FATType(a4)
	bne.s	lob_readentry
	move.l	LOB_NAME(a5),a6
	bsr	ExWantedHash
	bra	lob_readx

lob_readentry:
	move.l	a2,-(sp)
	pea	LOB_FROM(a5)
	bsr	ReadWanted
lob_entry:
	addq.w	#8,sp
	tst.w	d0
	beq.w	lob_ready		;read error
	bmi	lob_other

	move.b	(a2),d0
	beq.w	lob_done		;end of dir

	cmp.b	#MSDEB_DELETED,d0
	beq.w	lob_nomatch

	tst.l	d4			;in write mode do densify..
	bmi.s	lob_check
lob_densify:
	move.l	XMSDE_ExtKey(a2),d2	;where the entry starts
	move.w	XMSDE_ExtOffset(a2),d3
	tst.l	d2
	bne.s	lob_start
	move.l	XMSDE_Key(a2),d2
	move.w	XMSDE_Offset(a2),d3
lob_start:
	cmp.l	LOB_TO(a5),d2
	bne.s	lob_move

	cmp.w	LOB_TO+4(a5),d3
	beq.s	lob_isopt
lob_move:
	pea	LOB_TO(a5)
	move.l	a2,-(sp)
	bsr	MoveXMSDE		;..target dir
	addq.l	#8,sp
	bra.s	lob_check

lob_isopt:
	move.l	LOB_FROM(a5),LOB_TO(a5)
	move.w	LOB_FROM+4(a5),LOB_TO+4(a5)

;- - evaluate entry  - - - - - - - - - - - - - - - - - - - -

; NameMatch suffix: long name compare, units through ExSameRest<suffix>

NameMatch	macro
lob_check\1:
	btst	#3,MSDE_Flags(a2)
	bne.w	lob_nomatch\1		;ignore disk name

	lea	XMSDE_FullName(a2),a0	;&long name..
	move.b	(a0),d2
	beq.s	lob_oldstyle\1		;..not available

	move.l	LOB_NAME(a5),a1		;&desired name..
	move.b	#$df,d2			;long name present
lob_cfull\1:
	move.b	(a1)+,d1
	beq.s	lob_cf1\1

	cmp.b	#'/',d1			;..may contain further components
	beq.s	lob_cf1\1

	move.b	(a0)+,d0
	beq.s	lob_cdend\1

	cmp.b	d0,d1
	beq.s	lob_cfull\1
	or.b	#$20,d0
	or.b	#$20,d1
	cmp.b	d0,d1
	bne	lob_cother\1
	cmp.b	#'a',d0
	bcs	lob_cother\1
	cmp.b	#'z',d0
	bls.s	lob_cfull\1		;ASCII letter in the other case
lob_cother\1:
	tst.b	d0
	bmi	lob_cunits\1
	tst.b	d1
	bmi	lob_cunits\1
	move.b	-1(a0),d0		;the disk byte before or.b, for ^ and @
	cmp.b	EscChar(a4),d0
	beq	lob_cunits\1
	tst.b	LOB_ESC(a5)
	beq	lob_oldstyle\1		;plain ASCII differs
lob_cunits\1:
	movem.l	a2/a6,-(sp)
	lea	XMSDE_FullName(a2),a2	;start of the disk name
	move.l	LOB_NAME(a5),a6		;the wanted name component
	bsr	ExSameRest\1		;escapes, characters from $80
	movem.l	(sp)+,a2/a6
	tst.l	d0
	bne	lob_chit\1
	bra	lob_oldstyle\1
lob_cdend\1:
	tst.b	LOB_ESC(a5)
	bne	lob_cunits\1		;the wanted name may hold a %% for a %
	bra	lob_oldstyle\1
lob_cf1\1:
	tst.b	(a0)
	beq.s	lob_chit\1		;long name fits
	endm

	NameMatch

lob_oldstyle:
	move.l	a2,a0			;MSDE_Name
	lea	LOB_NAMEBUF(a5),a1
	moveq.l	#10,d0			;8 + 3 chars
lob_cstd:
	cmpm.b	(a1)+,(a0)+
	dbne	d0,lob_cstd
	bne	lob_nomatch		;wrong short name

	tst.b	d2
	bne	lob_double
lob_chit:
	moveq.l	#$ffffff80,d0
	or.l	d4,d0			;no special modes here
	move.l	d0,-(sp)
	move.l	a2,-(sp)
	move.l	LOB_DIRXL(a5),-(sp)
	bsr	xLock
	add.w	#12,sp
	move.l	d0,d3
	beq.w	lob_ready		;eg. in use

	btst	#30,d4			;in FORCE_MODE..
	bne.s	lob_chdir

	cmp.l	LOB_IGNOREXL(a5),d3	;..ignore..
	bne.s	lob_chdir

	move.l	d3,a1
	bsr	CloseXLock
	cmp.w	#-2,FATType(a4)
	bne.s	lob_nomatch		;..this one
	bra	lob_nomatchX

lob_parent:
	move.l	LOB_DIRXL(a5),a0
	bsr	xParent
	move.l	d0,d3
	beq.w	lob_notfound		;above root is impossible
lob_chdir:
	move.l	LOB_DIRXL(a5),a1
	bsr	CloseXLock
	move.l	d3,LOB_DIRXL(a5)	;continue in this Object
	move.l	LOB_NAMENEXT(a5),LOB_NAME(a5)
	bra.w	lob_scandir

;	another long name, left out: only the short name counts
lob_other:
	move.l	a2,a0			;MSDE_Name
	lea	LOB_NAMEBUF(a5),a1
	moveq.l	#10,d0			;8 + 3 chars
lob_ostd:
	cmpm.b	(a1)+,(a0)+
	dbne	d0,lob_ostd
	beq.s	lob_reread
	tst.l	d4
	bpl	lob_densify
	bra.s	lob_nomatch
lob_reread:
	move.l	XMSDE_ExtKey(a2),LOB_FROM(a5)
	move.w	XMSDE_ExtOffset(a2),LOB_FROM+4(a5)
	move.l	a2,-(sp)
	pea	LOB_FROM(a5)
	bsr	ReadXMSDE		;with the long name
	bra	lob_entry

lob_double:
	bclr	#28,d4			;"short name in use"
lob_nomatch:
	tst.l	LOB_FROM(a5)
	bne.w	lob_readentry		;check next entry

lob_done:
	tst.l	d4			;existing Object or..
	bmi.w	lob_notfound		;..even dir not found

;- - create new Object - - - - - - - - - - - - - - - - - -

	moveq.l	#ID_VALIDATED,d0
	cmp.l	DiskState(a4),d0
	bne.w	lob_readonly		;Disk read only

	clr.w	ErrorNum(a4)		;OK for create
	cmp.w	#-2,FATType(a4)
	beq	lob_exfat
	btst	#28,d4
	bne.s	lob_copy		;if in use..

	pea	LOB_NAMEBUF(a5)
	move.l	LOB_DIRBLOCK(a5),-(sp)
	bsr	UniqueStdName		;..get a unique short name
	addq.l	#8,sp
	tst.l	d0
	beq.w	lob_ready		;read error
lob_copy:
	lea	LOB_NAMEBUF(a5),a0
	move.l	a2,a1
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+		;copy short name
	ZCLRL_INIT d0
	ZCLRW	(a1),d0	;MSDE_unused1 and MSDE_CMilSecs
	ZCLRW	MSDE_1H(a2),d0
	ZCLRW	MSDE_1L(a2),d0
	ZCLRL	MSDE_FSize(a2),d0

	moveq.l	#-1,d0
	move.l	d0,XMSDE_ExtKey(a2) ;"extended entry" for CheckDirSpace()

	move.l	LOB_NAME(a5),a0
	move.l	a2,a1
	bsr	ExShowName		;long name as a listing shows it
	lea	XMSDE_FullName(a2),a0
	bsr	ExCountUnits		;UTF-16 units
	add.w	#12,d0
	divu.w	#13,d0
	move.b	d0,XMSDE_ExtNum(a2)	;extension count

	move.l	a2,-(sp)
	pea	LOB_TO(a5)
	move.l	LOB_DIRXL(a5),-(sp)
	bsr	CheckDirSpace
	add.w	#12,sp
	move.w	LOB_TO+4(a5),XMSDE_ExtOffset(a2)
	move.l	LOB_TO(a5),XMSDE_ExtKey(a2)
	beq.w	lob_ready		;dir full
	move.l	LOB_TO(a5),XMSDE_Key(a2) ;a free slot, not the last entry read
	move.w	LOB_TO+4(a5),XMSDE_Offset(a2)

lob_xlock:
	moveq.l	#$ffffff80,d0
	or.l	d4,d0			;no special modes
	move.l	d0,-(sp)
	move.l	a2,-(sp)
	move.l	LOB_DIRXL(a5),-(sp)
	bsr	xLock
	add.w	#12,sp
	move.l	d0,NewObject(a4)
	beq.w	lob_ready		;no mem

	pea	2.w			;set all 3 time stamps..
	move.l	d0,-(sp)
	bsr	TouchXLock		;..and save new entry
	addq.w	#8,sp
	tst.l	d0
	beq.w	lob_failed
	pea	1.w
	move.l	LOB_DIRXL(a5),-(sp)
	bsr	TouchXLock		;touch dir
	addq.w	#8,sp
	cmp.w	#-2,FATType(a4)
	beq	lob_created		;exFAT dirs keep their free entries

;- - optimize: mark rest of dir as unused  - - - - - - - - -

lob_killtail:
	move.l	NewObject(a4),a0
	move.l	XL_Key(a0),d2
	move.w	XL_Offset(a0),d3
	move.l	d2,d0
	bsr	Block2Cluster
	move.l	d0,d4
	beq.s	lob_ktstart		;unless in fixed size root..

	bsr	NextCluster
	cmp.l	#FAT_READ_ERROR,d0
	beq.w	lob_created
	tst.l	d0
	ble.s	lob_ktstart		;..free following..

	bsr	FreeChain		;..clusters
	tst.l	d0
	beq.w	lob_created
	move.l	d4,d0
	moveq.l	#-1,d1
	bsr	PutFATEntry		;cut cluster chain here
	tst.l	d0
	beq.w	lob_created
lob_ktstart:
	bsr	NextMSDE		;start below new entry
lob_ktblock:
	move.l	d2,d0
	beq.w	lob_created		;end of dir

	bsr	ReadDirBlock
	move.l	a0,a3			;&Block buffer
	move.l	d0,a2			;&Block contents
	moveq.l	#0,d4			;"no changes yet"
	tst.l	d0
	beq.w	lob_created		;read error
lob_ktentry:
	move.l	a2,a0
	add.w	d3,a0			;&entry
	tst.b	(a0)
	bne.s	lob_ktclear

	moveq.l	#0,d2			;already marked from here, stop
	bra.s	lob_ktnext
lob_ktclear:
	moveq.l	#1,d4			;"Block changed"..
	moveq.l	#MSDE_Sizeof/8-1,d0
	ZCLRL_INIT d1			;68000 only: zero reg for CLRQ
lob_ktloop:
	CLRQ	(a0)+,d1		;..because entry now deleted
	dbf	d0,lob_ktloop

	bsr	NextMSDE
	tst.w	d3
	bne.s	lob_ktentry		;on with same block
lob_ktnext:
	tst.w	d4
	beq.s	lob_ktblock

	move.l	a3,a0
	move.l	a2,d0
	bsr	BlockChanged
	bra.s	lob_ktblock

;- - Done!!! - - - - - - - - - - - - - - - - - - - - - - - -

lob_created:
	tst.w	WriteFault(a4)
	beq.s	lob_ready
lob_failed:
	move.l	NewObject(a4),a1	;the new entry is not on the disk
	clr.l	NewObject(a4)
	bsr	CloseXLock
	tst.w	ErrorNum(a4)
	bne.s	lob_ready
	move.w	#225,ErrorNum(a4)
	bra.s	lob_ready

lob_notfound:
	move.w	#205,ErrorNum(a4)	;"not found"
lob_ready:
	move.l	LOB_DIRXL(a5),a1
	bsr	CloseXLock		;free base dir
	moveq.l	#0,d0
lob_end:
	movem.l	(sp)+,d2-d4/a2-a3
	unlk	a5
	rts

lob_found:
	move.l	LOB_DIRXL(a5),d0	;Object found,..
	move.l	d0,a0
	cmp.w	#-2,XL_OpenCnt(a0)
	bgt.s	lob_end			;..keep XLock

	btst	#5,LOB_MODE(a5)		;do open exclusive..
	beq.s	lob_end			;..XLock multiple times

	move.w	#202,ErrorNum(a4)	;"in use"
	bra.s	lob_ready

;	no entry has such a name, and none is made with its first characters.
;	205 on a lookup lets dos.library try the next directory of an assign
lob_toolong:
	move.w	#205,ErrorNum(a4)
	cmp.l	a1,d3
	bne.s	lob_tlend		;a directory of the path
	tst.l	LOB_MODE(a5)
	bmi.s	lob_tlend
	move.w	#210,ErrorNum(a4)	;create: invalid component name
lob_tlend:
	moveq.l	#0,d0
	bra.w	lob_end

lob_wrongtype:
	move.w	#212,ErrorNum(a4)	;file instead of dir??
	bra.s	lob_ready

lob_readonly:
	move.w	#214,ErrorNum(a4)
	bra.s	lob_ready

;- - create an exFAT object: describe it, find room, lock it - -

lob_exfat:
	move.l	#"    ",d0
	move.l	d0,MSDE_Name(a2)	;blank short name
	move.l	d0,MSDE_Name+4(a2)
	move.w	d0,MSDE_Name+8(a2)
	move.b	d0,MSDE_Name+10(a2)
	move.b	#$20,MSDE_Flags(a2)
	lea	MSDE_unused1(a2),a0
	moveq.l	#(MSDE_Sizeof-MSDE_unused1)/4-1,d1
	moveq.l	#0,d0
lex_clear:
	move.l	d0,(a0)+
	dbf	d1,lex_clear
	clr.l	XMSDE_SizeHi(a2)
	clr.l	XMSDE_VDL(a2)
	clr.l	XMSDE_VDLHi(a2)
	clr.l	XMSDE_MMilSecs(a2)
	clr.l	XMSDE_Owner(a2)
	clr.l	XMSDE_ExtKey(a2)
	clr.w	XMSDE_ExtOffset(a2)
	move.l	LOB_NAME(a5),a0
	move.l	a2,a1
	bsr	ExShowName		;name as a listing shows it
	lea	XMSDE_FullName(a2),a0
	bsr	ExBadName
	bne	lex_badname
	bsr	ExCountUnits		;UTF-16 units
	moveq.l	#14,d1
	add.w	d0,d1
	divu.w	#15,d1
	and.l	#$ffff,d1
	addq.l	#2,d1			;primary + stream + name entries
	add.w	ExCarryNum(a4),d1	;entries a rename takes over
	moveq.l	#19,d0
	cmp.l	d0,d1
	bhi	lex_badname		;set larger than 18 secondary entries
	move.l	d1,-(sp)
	move.l	LOB_DIRXL(a5),-(sp)
	bsr	ExFindSlots
	addq.l	#8,sp
	tst.l	d0
	beq	lob_ready		;no room (ErrorNum set)
	move.l	d0,XMSDE_Key(a2)
	move.w	d1,XMSDE_Offset(a2)
	move.l	d0,XMSDE_ExtKey(a2)
	move.w	d1,XMSDE_ExtOffset(a2)
	bra	lob_xlock
lex_badname:
	move.w	#210,ErrorNum(a4)	;invalid component name
	bra	lob_ready

;- - scan an exFAT dir, which is not densified  - - - - - -

lob_nomatchX:
	tst.l	LOB_FROM(a5)
	beq	lob_done
lob_readx:
	move.l	a2,-(sp)
	pea	LOB_FROM(a5)
	move.w	WantedLen(a4),ExOnlyLen(a4)
	bsr	ReadXMSDEx
	clr.w	ExOnlyLen(a4)
	addq.w	#8,sp
	tst.w	d0
	beq	lob_xend
	move.b	(a2),d0
	beq	lob_done		;end of dir
	cmp.b	#MSDEB_DELETED,d0
	beq	lob_nomatchX
	bra	lob_checkX
lob_xend:
	tst.l	LOB_FROM(a5)
	bne	lob_ready		;read error
	bra	lob_done		;end of a dir without an unused entry

;	name compare through the volume's up-case table
	NameMatch X
lob_oldstyleX:
	bra	lob_nomatchX		;exFAT has no short names
lob_chitX:
	bra	lob_chit

;--- open XLock --------------------------------------------
; a0 <- struct XLock *xl or 0 for "root dir";
; d0 -> *xl or 0

ForceOpenXLock:
	moveq.l	#-1,d1			;special LocateObj() mode
	bra.s	oxl_start

OpenXLock:
	moveq.l	#0,d1
oxl_start:
	move.l	a0,d0
	bne.s	oxl_1

	move.l	RootXLock(a4),d0
	beq.s	oxl_nodisk		;no medium: there is no root dir
	move.l	d0,a0
oxl_1:
	tst.w	XL_OpenCnt(a0)
	bgt.s	oxl_open

	tst.w	d1
	bne.s	oxl_force

	move.w	#202,ErrorNum(a4)	;exclusive access
	moveq.l	#0,d0
oxl_end:
	rts

oxl_open:
	addq.w	#1,XL_OpenCnt(a0)
	bra.s	oxl_end

oxl_force:				;open exclusive XLock..
	subq.w	#1,XL_OpenCnt(a0)	;..multiple times internally
	bra.s	oxl_end

oxl_nodisk:				;d0 is the zero RootXLock
	move.w	#226,ErrorNum(a4)	;no disk inserted
	bra.s	oxl_end

;--- get parent dir XLock ----------------------------------
; a0 <- struct XLock *this;
; d0 -> struct XLock *parent;

xParent:
	move.l	a0,d0
	beq.s	xpa_error

	move.l	XL_Parent(a0),d0
	beq.s	xpa_end

	move.l	d0,a0
	bsr	OpenXLock
xpa_end:
	rts

xpa_error:
	move.w	#205,ErrorNum(a4)
	bra.s	xpa_end

;--- close XLock -------------------------------------------
; a1 <- struct XLock *xl;
; d0 -> BOOL ok;

CloseXLock:
	movem.l	d2-d3,-(sp)
	move.l	a1,d2
	beq.s	cxl_end
cxl_loop:
	move.l	d2,a1			;&XLock
	moveq.l	#-1,d1			;shared or..
	move.w	XL_OpenCnt(a1),d0
	bgt.s	cxl_1

	moveq.l	#1,d1			;..exklusive XLock
cxl_1:
	add.w	d1,d0			;1 less user
	move.w	d0,XL_OpenCnt(a1)
	bne.s	cxl_end			;still used

	move.l	4(a1),d3		;&previous XLock or &XLock list
	bsr	MyRemove		;remove XLock
	move.l	d2,a1
	btst	#3,XL_MSDE+MSDE_Flags(a1)
	beq.s	cxl_free		;when removed root XLock..

	move.l	d3,a0
	addq.l	#4,d3
	cmp.l	(a0),d3
	bne.s	cxl_free		;..and XLockList now empty..

	pea	-XDOL_XLockList(a0)
	bsr	UnMountVolume		;..free VolumeNode
	addq.w	#4,sp
cxl_free:
	move.l	d2,a1
	move.l	XL_Parent(a1),d2
	moveq.l	#XL_Sizeof/4,d0
	lsl.l	#2,d0
	CALLEXEC FreeMem		;free XLock mem
	tst.l	d2			;if present..
	bne.s	cxl_loop		;..close parent dir
cxl_end:
	moveq.l	#TRUE,d0
	movem.l	(sp)+,d2-d3
	rts

;--- Object name ExtMSDirEntry -> BSTR ----------------------
; a0 <- struct ExtMSDirEntry *source
; a1 <- char *target

GetBName:
	movem.l	a2-a3,-(sp)
	move.l	a0,a3			;&source
	move.l	a1,a2			;&target
	moveq.l	#0,d0
	move.b	XMSDE_FNLength(a0),d0
	beq.s	gbn_standard		;if present..

	addq.w	#2,d0
	add.w	#XMSDE_FNLength,a0
gbn_full:
	move.l	(a0)+,(a1)+		;..use long name
	subq.w	#4,d0
	bgt.s	gbn_full
	bra.w	gbn_end

gbn_standard:
	addq.l	#1,a1			;room for length byte
	btst	#3,MSDE_Flags(a0)
	beq.s	gbn_filename

	moveq.l	#11,d0
	bsr	SpcStrCopy		;Disk name (<= 11 chars)
	bra.s	gbn_namelen

gbn_filename:
	moveq.l	#0,d1			;no % yet
	moveq.l	#8,d0
	bsr	SpcFieldCopy		;file-/dir name (<= 8)
	move.b	#'.',(a1)+		;dot
	move.l	a1,-(sp)
	lea	8(a3),a0
	moveq.l	#3,d0
	bsr	SpcFieldCopy		;Name extension (<= 3)
	cmp.l	(sp)+,a1
	bne.s	gbn_ext

	subq.l	#1,a1			;no ext, no dot
gbn_ext:
	tst.l	d1
	beq.s	gbn_namelen		;no %
	clr.b	(a1)
	lea	1(a2),a0
	bsr	ExShowPct
	lea	-1(a0),a1		;end with the %%
gbn_namelen:
	clr.b	(a1)			;C String termination AND..
	move.l	a2,a0
	move.l	a1,d0
	sub.l	a0,d0
	subq.l	#1,d0
	move.b	d0,(a0)+		;..Name length
	cmp.b	#$05,(a0)
	bne.s	gbn_convert

	move.b	#$e5,(a0)		;secial case 1. char = MSDE_DELETED
gbn_convert:
	cmp.w	#-2,FATType(a4)
	beq.s	gbn_end			;exFAT: an Amiga name already
	bsr	StrPc2Amiga		;Name PC437 -> Amiga
	move.w	#$0c00,d0
	and.w	CmdFlags(a4),d0
	beq.s	gbn_end			;keep uppercase

	btst	#3,MSDE_Flags(a3)
	bne.s	gbn_end			;no Disk name

	move.l	a2,a0
	addq.l	#1,a0
	btst	#10,d0
	beq.s	gbn_lnext

	tst.b	(a0)+			;mode "L": keep 1. char
	beq.s	gbn_end
	bra.s	gbn_lnext
gbn_lloop:
	cmp.b	#'A',d0
	bcs.s	gbn_lnext

	cmp.b	#'Z'+1,d0
	bcs.s	gbn_ldown

	cmp.b	#$c0,d0
	bcs.s	gbn_lnext

	cmp.b	#$df,d0
	bcc.s	gbn_lnext
gbn_ldown:
	or.b	#32,d0			;to lower
	move.b	d0,-1(a0)
gbn_lnext:
	move.b	(a0)+,d0
	bne.s	gbn_lloop
gbn_end:
	movem.l	(sp)+,a2-a3
	rts

;--- space trim string -------------------------------------
; a0 <-> &source
; a1 <-> &target
; d0 <-> length

SpcStrCopy:
	move.l	a1,d1
ssc_loop:
	move.b	(a0),(a1)+
	cmp.b	#' ',(a0)+
	beq.s	ssc_next

	move.l	a1,d1
ssc_next:
	subq.w	#1,d0
	bgt.s	ssc_loop

	move.l	d1,a1
	rts

;--- 8.3 field without its trailing spaces -----------------
; a0 <- field, d0.w <- its length, a1 <-> &target;
; d1 -> -1 when a % was copied, else kept; a0 changed

SpcFieldCopy:
	move.l	d2,-(sp)
	move.b	EscChar(a4),d2
	add.w	d0,a0
	subq.w	#1,d0
sfc_trim:
	cmp.b	#' ',-(a0)
	dbne	d0,sfc_trim
	beq.s	sfc_end			;only spaces
	sub.w	d0,a0
sfc_copy:
	move.b	(a0),(a1)+
	cmp.b	(a0)+,d2
	dbeq	d0,sfc_copy
	bne.s	sfc_end
	moveq.l	#-1,d1			;a % was copied
	subq.w	#1,d0
	bpl.s	sfc_copy
sfc_end:
	move.l	(sp)+,d2
	rts

;--- extra timestamps MSDE -> BStr -------------------------
; <- struct MSDirEntry *source, char *target;

TimeMSDE2BStr:
	move.l	8(sp),a1		;&target
	addq.l	#1,a1			;room for length byte
	move.l	4(sp),a0		;&MSDirEntry
	move.w	MSDE_CDate(a0),d0
	beq.s	tm2b_adate		;no creation date

	move.l	UIText+7*4(a4),a0
tm2b_t1:
	move.b	(a0)+,(a1)+
	bne.s	tm2b_t1

	move.b	#' ',-1(a1)
	bsr	MSDate2Str
	move.b	#' ',(a1)+
	move.l	4(sp),a0
	move.w	MSDE_CTime(a0),d1
	rol.w	#5,d1
	moveq.l	#$1f,d0
	and.w	d1,d0
	bsr	Num2Str2		;h
	move.b	#':',(a1)+
	rol.w	#6,d1
	moveq.l	#$3f,d0
	and.w	d1,d0
	bsr	Num2Str2		;m
	move.b	#':',(a1)+
	rol.w	#6,d1
	moveq.l	#$3e,d0
	and.w	d1,d0
	cmp.b	#100,MSDE_CMilSecs(a0)
	bcs.s	tm2b_1

	addq.w	#1,d0
tm2b_1:
	bsr	Num2Str2		;s
	move.w	MSDE_ADate(a0),d1
	beq.s	tm2b_end		;no..

	move.b	#',',(a1)+
	move.b	#' ',(a1)+
	bra.s	tm2b_t2
tm2b_adate:
	move.w	MSDE_ADate(a0),d1
	beq.s	tm2b_end		;..read date
tm2b_t2:
	move.l	UIText+8*4(a4),a0
tm2b_t3:
	move.b	(a0)+,(a1)+
	bne.s	tm2b_t3

	move.b	#' ',-1(a1)
	move.w	d1,d0
	bsr	MSDate2Str
tm2b_end:
	clr.b	(a1)
	move.l	8(sp),a0
	move.l	a1,d0
	sub.l	a0,d0
	subq.l	#1,d0
	move.b	d0,(a0)			;BStr length
	rts

;--- # -> 2 char string ------------------------------------
; d0 <-  #
; a1 <-> &string

Num2Str2:
	divu.w	#10,d0
	or.l	#'0'<<16+'0',d0
	move.b	d0,(a1)+
	swap	d0
	move.b	d0,(a1)+
	rts

;--- MS date -> string -------------------------------------
; d0 <-  MS date
; a1 <-> &string

MSDate2Str:
	move.w	d0,d1
	moveq.l	#$1f,d0
	and.w	d1,d0
	bsr	Num2Str2		;day
	move.b	#'.',(a1)+
	ror.w	#5,d1
	moveq.l	#$f,d0
	and.w	d1,d0
	bsr	Num2Str2		;month
	move.b	#'.',(a1)+
	ror.w	#4,d1
	moveq.l	#$7f,d0
	and.w	d1,d0
	add.w	#1980,d0
	move.l	d0,d1
	divu.w	#100,d1
	move.w	d1,d0
	bsr	Num2Str2		;year
	moveq.l	#0,d0
	swap	d1
	move.w	d1,d0
	bra	Num2Str2		;year part 2

;--- write standard dir entry ------------------------------
; a0 <- &XMSDE
; d0 -> BOOL

WriteMSDE:
	cmp.w	#-2,FATType(a4)
	beq	ExWriteStd
WriteMSDEFat:
	move.l	a2,-(sp)
	move.l	a0,a2			;&XMSDE
	move.l	XMSDE_Key(a2),d0
	beq.s	wms_ok

	bsr	ReadDirBlock
	tst.l	d0
	beq.s	wms_end

	bsr	BlockChanged
	move.l	a2,a0
	move.l	d0,a1
	add.w	XMSDE_Offset(a2),a1
	bsr	RCopyMSDE
wms_ok:
	moveq.l	#TRUE,d0
wms_end:
	move.l	(sp)+,a2
	rts

;--- 4 bytes of an exFAT set checksum: \1 = An to read, \2 = Dn sum;
; d0 high bytes clear
EX_CKS4	macro
	rept	4
	move.b	(\1)+,d0
	ror.w	#1,\2
	add.w	d0,\2
	endr
	endm

;--- exFAT: fill in the primary and stream entries ---------
; Last access of a set. There is a date in memory but no time: the change
; time on the day of the change, otherwise 0:00. A later time on disk stays.
; a2 <- &primary entry, a3 <- &ExtMSDirEntry; d0/d1 trashed

ExPutAccess:
	move.l	d2,-(sp)
	move.w	MSDE_ADate(a3),d1
	moveq.l	#0,d2
	cmp.w	MSDE_Date(a3),d1
	bne	epa_1
	move.w	MSDE_Time(a3),d2
epa_1:
	ReadLE_W 18,a2,d0
	cmp.w	d1,d0
	bne	epa_set
	ReadLE_W 16,a2,d0
	cmp.w	d2,d0
	bcc	epa_end
epa_set:
	WriteLE_W 16,a2,d2
	WriteLE_W 18,a2,d1
epa_end:
	move.l	(sp)+,d2
	rts

; a2 <- &primary entry, a3 <- &ExtMSDirEntry; d0/d1 trashed

ExPutPrimary:
	moveq.l	#$37,d0
	and.b	MSDE_Flags(a3),d0
	move.b	d0,4(a2)		;attributes
	move.w	MSDE_CTime(a3),d0
	WriteLE_W 8,a2,d0
	move.w	MSDE_CDate(a3),d0
	WriteLE_W 10,a2,d0
	move.w	MSDE_Time(a3),d0
	WriteLE_W 12,a2,d0
	move.w	MSDE_Date(a3),d0
	WriteLE_W 14,a2,d0
	move.b	MSDE_CMilSecs(a3),20(a2)
	move.b	XMSDE_MMilSecs(a3),21(a2)
	bra	ExPutAccess

; a2 <- &stream entry, a3 <- &ExtMSDirEntry; d0/d1 trashed

ExPutStream:
	moveq.l	#1,d0			;allocation possible
	tst.b	MSDE_unused1(a3)
	beq	eps_1
	moveq.l	#3,d0			;..without FAT chain
eps_1:
	move.b	d0,1(a2)
	bsr	ExValidLen
	WriteLE_L 8,a2,d0		;ValidDataLength
	WriteLE_L 12,a2,d1
	move.l	MSDE_FSize(a3),d0
	WriteLE_L 24,a2,d0		;DataLength
	move.l	XMSDE_SizeHi(a3),d0
	WriteLE_L 28,a2,d0
	moveq.l	#0,d0
	move.w	MSDE_1H(a3),d0
	swap	d0
	move.w	MSDE_1L(a3),d0
	WriteLE_L 20,a2,d0		;FirstCluster
	rts

; a1 <- &set, d1 <- its length; d5 -> set checksum; d0 trashed

ExSumSet:
	moveq.l	#0,d5
	moveq.l	#0,d0
	move.b	(a1)+,d0		;bytes 0 and 1..
	ror.w	#1,d5
	add.w	d0,d5
	move.b	(a1)+,d0
	ror.w	#1,d5
	add.w	d0,d5
	addq.l	#2,a1			;..but not 2 and 3
	subq.w	#4,d1
	lsr.w	#2,d1
	subq.w	#1,d1			;4 bytes per round
exs_loop:
	EX_CKS4	a1,d5
	dbf	d1,exs_loop
	rts

;--- exFAT: update the primary and stream entries of an object ---
; Rewrites attributes, times, first cluster and size in place and fixes
; the set checksum; the name entries stay as they are.
; a0 <- &ExtMSDirEntry; d0 -> BOOL ok

ExWriteStd:
	movem.l	d2-d7/a2-a3,-(sp)
	move.l	a0,a3
	move.l	XMSDE_Key(a3),d2
	beq	ews_fail
	moveq.l	#0,d3
	move.w	XMSDE_Offset(a3),d3
	move.l	d2,d0
	bsr	ReadDirBlock
	tst.l	d0
	beq	ews_fail
	move.l	d0,a2
	add.w	d3,a2			;&primary entry
	cmp.b	#$85,(a2)
	bne	ews_fail		;not a file or dir entry
	moveq.l	#0,d4
	move.b	1(a2),d4		;secondary count
	move.w	d4,d6
	addq.w	#1,d6
	lsl.w	#5,d6
	add.w	d3,d6
	cmp.w	BlockSize(a4),d6
	bls	ews_loaded
	move.w	d4,d0
	addq.w	#1,d0
	bsr	LoadEntries		;read all blocks before one changes
	tst.l	d0
	beq	ews_fail
ews_loaded:
	move.l	d2,d0
	bsr	ReadDirBlock
	tst.l	d0
	beq	ews_fail
	bsr	BlockChanged
	move.l	d0,a2
	add.w	d3,a2
	bsr	ExPutPrimary
	clr.b	22(a2)			;UTC offsets: not valid, local time
	clr.b	23(a2)
	clr.b	24(a2)

	bsr	NextMSDE		;stream extension
	move.l	d2,d0
	beq	ews_fail
	bsr	ReadDirBlock
	tst.l	d0
	beq	ews_fail
	bsr	BlockChanged
	move.l	d0,a2
	add.w	d3,a2
	cmp.b	#$c0,(a2)
	bne	ews_fail
	bsr	ExPutStream

;- - set checksum - - - - - - - - - - - - - - - - - - - - -

	move.l	XMSDE_Key(a3),d2
	moveq.l	#0,d3
	move.w	XMSDE_Offset(a3),d3
	moveq.l	#0,d5			;checksum
	move.w	d4,d6
	addq.w	#1,d6			;entries in the set
	moveq.l	#0,d7			;0 = first entry
ews_sum:
	move.l	d2,d0
	beq	ews_fail
	bsr	ReadDirBlock
	tst.l	d0
	beq	ews_fail
	move.l	d0,a2
	add.w	d3,a2
	moveq.l	#0,d0
	moveq.l	#32/4-1,d1
	tst.w	d7
	bne	ews_byte
	move.b	(a2)+,d0		;first entry: bytes 0, 1,..
	ror.w	#1,d5
	add.w	d0,d5
	move.b	(a2)+,d0
	ror.w	#1,d5
	add.w	d0,d5
	addq.l	#2,a2			;..not the checksum field..
	moveq.l	#28/4-1,d1		;..and bytes 4 to 31
ews_byte:
	EX_CKS4	a2,d5
	dbf	d1,ews_byte
	moveq.l	#1,d7
	bsr	NextMSDE
	subq.w	#1,d6
	bne	ews_sum

	move.l	XMSDE_Key(a3),d0
	bsr	ReadDirBlock
	tst.l	d0
	beq	ews_fail
	bsr	BlockChanged
	move.l	d0,a2
	add.w	XMSDE_Offset(a3),a2
	move.w	d5,d0
	WriteLE_W 2,a2,d0
	moveq.l	#TRUE,d0
ews_end:
	movem.l	(sp)+,d2-d7/a2-a3
	rts
ews_fail:
	moveq.l	#FALSE,d0
	bra	ews_end

; a3 <- &ExtMSDirEntry; d0/d1 -> valid data length low/high, a dir's size

ExValidLen:
	move.l	XMSDE_VDL(a3),d0
	move.l	XMSDE_VDLHi(a3),d1
	btst	#4,MSDE_Flags(a3)
	beq	evl_end
	move.l	MSDE_FSize(a3),d0
	move.l	XMSDE_SizeHi(a3),d1
evl_end:
	rts

;--- up-case mapping ---------------------------------------
; Names hash and compare through the volume's up-case table, kept in
; memory from mount to unmount: 512 words for the units below 512, 257
; words with the number of ranges starting below each 256-unit page,
; then the ranges of the units from 512 the table changes, sorted,
; 8 bytes each: first unit, last unit, delta, mask. A range maps each
; unit u with (u - first) & mask = 0 to u + delta, the others stay.
; A table that is missing, unreadable, malformed, fails its checksum
; or does not fit in memory is not used: the built-in rules fold and
; the volume stays read only.

EXUP_PAGES	= 512*2			;page index
EXUP_RANGES	= 512*2+257*2		;ranges

; d0 <- UTF-16 code unit; d0 -> its upper case form; registers kept

ExUpperUnit:
	tst.l	ExUpper(a4)
	beq	UpperUnit		;no table: built-in rules
	and.l	#$ffff,d0
	cmp.w	#512,d0
	bcc	euu_high
	move.l	a0,-(sp)
	move.l	ExUpper(a4),a0
	add.w	d0,d0
	move.w	(a0,d0.w),d0
	move.l	(sp)+,a0
	rts
euu_high:
	movem.l	d1-d3/a0,-(sp)
	move.l	ExUpper(a4),a0
	move.w	d0,d3
	lsr.w	#8,d3
	add.w	d3,d3
	lea	EXUP_PAGES(a0),a0
	add.w	d3,a0
	moveq.l	#0,d1
	move.w	(a0)+,d1		;ranges below the page
	moveq.l	#0,d2
	move.w	(a0),d2			;ranges below the next one
	subq.l	#1,d1			;the last one below may reach in
	bcc	euu_low
	moveq.l	#0,d1
euu_low:
	sub.l	d1,d2			;ranges to look at
	lsl.l	#3,d1
	move.l	ExUpper(a4),a0
	lea	EXUP_RANGES(a0),a0
	add.l	d1,a0
euu_halve:
	cmp.l	#8,d2
	bls	euu_scan
	move.l	d2,d3
	lsr.l	#1,d3
	move.l	d3,d1
	lsl.l	#3,d1
	cmp.w	(a0,d1.l),d0
	bcs	euu_lower		;in the lower half
	add.l	d1,a0
	sub.l	d3,d2
	bra	euu_halve
euu_lower:
	move.l	d3,d2
	bra	euu_halve
euu_scan:
	subq.l	#1,d2
	bcs	euu_end			;no range
	cmp.w	(a0),d0
	bcs	euu_end			;below the first one
	bra	euu_next
euu_step:
	cmp.w	8(a0),d0
	bcs	euu_hit			;the next one starts above
	addq.l	#8,a0
euu_next:
	dbf	d2,euu_step
euu_hit:
	cmp.w	2(a0),d0
	bhi	euu_end			;behind it
	move.w	d0,d1
	sub.w	(a0),d1
	and.w	6(a0),d1
	bne	euu_end			;a unit it skips
	add.w	4(a0),d0
euu_end:
	movem.l	(sp)+,d1-d3/a0
	rts

;--- find free directory entries ---------------------------
; <- struct XLock *dir, ULONG # entries needed;
; -> d0 = Block # (0: none), d1 = Offset of the first free entry.
; The dir grows when it has no room.

ExFindSlots:
	movem.l	d2-d7/a2,-(sp)
	move.l	32(sp),a0		;&XLock of the dir
	move.l	36(sp),d7		;entries needed
	bsr	DirBlock
	moveq.l	#0,d3
	moveq.l	#0,d4
	moveq.l	#0,d5
	moveq.l	#0,d6			;length of the run so far
	move.l	d0,d2
	beq	efs_extend		;no cluster yet
efs_loop:
	move.l	d2,d0
	bsr	ReadDirBlock
	tst.l	d0
	beq	efs_fail
	move.l	d0,a2
	add.w	d3,a2
efs_type:
	tst.b	(a2)
	bmi	efs_used
	tst.w	d6
	bne	efs_run
	move.l	d2,d4			;a new run starts here
	move.w	d3,d5
efs_run:
	addq.w	#1,d6
	cmp.w	d7,d6
	beq	efs_found
	bra	efs_next
efs_used:
	moveq.l	#0,d6
efs_next:
	add.w	#MSDE_Sizeof,a2
	bsr	NextMSDE
	tst.w	d3
	bne	efs_type		;same block
	tst.l	d2
	bne	efs_loop
efs_extend:
	move.l	32(sp),-(sp)
	bsr	ExtendDirEx		;no room left: enlarge the dir
	addq.l	#4,sp
	move.l	d0,d2
	beq	efs_fail
	moveq.l	#0,d3
	bra	efs_loop
efs_found:
	move.l	d4,d0
	moveq.l	#0,d1
	move.w	d5,d1
	bra	efs_end
efs_fail:
	moveq.l	#0,d0
	moveq.l	#0,d1
efs_end:
	movem.l	(sp)+,d2-d7/a2
	rts

;--- enlarge an exFAT dir ----------------------------------
; <- struct XLock *dir;
; -> ULONG new Block # or 0. The new cluster is zero filled, a dir's
; own size and first cluster are written to its entry.

ExtendDirEx:
	link.w	a5,#-4
	movem.l	d2-d3/a2-a3,-(sp)
	move.l	8(a5),a3
	move.l	RootCluster(a4),d0
	tst.l	XL_Parent(a3)
	beq	xdx_1
	moveq.l	#0,d0
	move.w	XL_MSDE+MSDE_1H(a3),d0
	swap	d0
	move.w	XL_MSDE+MSDE_1L(a3),d0
	move.l	d0,d2
	lea	XL_MSDE(a3),a0
	bsr	ExWriteStd		;the new size must get there
	tst.l	d0
	beq	xdx_fail
	move.l	d2,d0
xdx_1:
	move.l	d0,d2			;start cluster, 0 for a new dir
	bsr	ExtendChain
	tst.l	d0
	bmi	xdx_fail
	tst.l	d2
	bne	xdx_have
	move.w	d0,XL_MSDE+MSDE_1L(a3)	;first cluster of a new dir
	swap	d0
	move.w	d0,XL_MSDE+MSDE_1H(a3)
	swap	d0
xdx_have:
	bsr	Cluster2Block
	move.l	d0,-4(a5)
	move.l	d0,d2
	moveq.l	#0,d3
	move.l	ClusterBlocks(a4),d3
xdx_loop:
	move.l	d2,d0
	moveq.l	#RB_DIRNEW,d1
	bsr	ReadBlocks
	tst.l	d0
	beq	xdx_nomem
	move.l	d0,a2
	bsr	BlockChanged
	move.l	a2,a0
	move.w	BlockSize(a4),d1
	moveq.l	#0,d0
xdx_clear:
	move.l	d0,(a0)+
	subq.w	#4,d1
	bgt	xdx_clear
	addq.l	#1,d2
	subq.l	#1,d3
	bgt	xdx_loop
	tst.l	XL_Parent(a3)
	beq	xdx_done		;the root has no entry of its own
	move.l	ClusterSize(a4),d0
	add.l	d0,XL_MSDE+MSDE_FSize(a3)
	bcc	xdx_write
	addq.l	#1,XL_MSDE+XMSDE_SizeHi(a3)
xdx_write:
	lea	XL_MSDE(a3),a0
	bsr	ExWriteStd
	tst.l	d0
	bne	xdx_done
	bsr	LatchWriteFault		;chain and size would differ
	bra	xdx_fail
xdx_done:
	move.l	-4(a5),d0
xdx_end:
	movem.l	(sp)+,d2-d3/a2-a3
	unlk	a5
	rts
xdx_nomem:
	cmp.w	#225,ErrorNum(a4)
	beq	xdx_fail		;a read error stays one
	move.w	#103,ErrorNum(a4)
xdx_fail:
	moveq.l	#0,d0
	bra	xdx_end

;--- write (extended) dir entry, exFAT ---------------------
; A deleted entry (first byte MSDEB_DELETED) frees its whole set, any
; other writes a new set at XMSDE_ExtKey/ExtOffset: primary, stream and
; name entries with name hash and checksum.
; <- struct ExtMSDirEntry *entry, struct DiskKey *next entry or 0;

EXW_SET		= -19*32

WriteXMSDEx:
	link.w	a5,#EXW_SET
	movem.l	d2-d7/a2-a3,-(sp)
	move.l	8(a5),a3
	cmp.b	#MSDEB_DELETED,(a3)
	beq	exw_delete

;- - build the set in a buffer  - - - - - - - - - - - - - - -

	lea	EXW_SET(a5),a2
	move.w	#19*32/4-1,d0
	moveq.l	#0,d1
exw_clear:
	move.l	d1,(a2)+
	dbf	d0,exw_clear
	lea	EXW_SET(a5),a2
	tst.b	XMSDE_FNLength(a3)
	beq	exw_fail
	lea	XMSDE_FullName(a3),a0
	bsr	ExCountUnits
	move.l	d0,d4			;name length in UTF-16 units
	moveq.l	#14,d5
	add.w	d4,d5
	divu.w	#15,d5
	and.l	#$ffff,d5		;# name entries
	move.b	#$85,(a2)
	move.l	d5,d0
	addq.b	#1,d0
	move.b	d0,1(a2)		;secondary count
	bsr	ExPutPrimary

	lea	32(a2),a2		;stream extension
	move.b	#$c0,(a2)
	move.b	d4,3(a2)		;name length
	bsr	ExPutStream

;	name entries and name hash
	lea	XMSDE_FullName(a3),a1
	lea	32(a2),a0
	move.l	CodePage(a4),a6
	moveq.l	#0,d6			;hash
	move.w	d4,d3			;units to go
	moveq.l	#0,d4			;no pending low surrogate
exw_nentry:
	move.b	#$c1,(a0)+
	addq.l	#1,a0
	moveq.l	#15-1,d7
exw_nunit:
	bsr	ExNextUnit
	move.w	d0,d2
	WriteLE_W 0,a0,d2
	addq.l	#2,a0
	bsr	ExUpperUnit
	move.w	d0,d2
	and.w	#$ff,d0
	ror.w	#1,d6			;hash the low byte..
	add.w	d0,d6
	lsr.w	#8,d2
	ror.w	#1,d6			;..then the high byte
	add.w	d2,d6
	subq.w	#1,d3
	beq	exw_nend
	dbf	d7,exw_nunit
	bra	exw_nentry
exw_nend:
	lea	EXW_SET+32(a5),a0
	move.w	d6,d0
	WriteLE_W 4,a0,d0		;NameHash
	move.w	ExCarryNum(a4),d0
	beq	exw_sum0
	add.b	d0,EXW_SET+1(a5)	;secondary count
	move.w	d5,d1
	addq.w	#2,d1
	lsl.w	#5,d1
	lea	EXW_SET(a5),a0
	add.w	d1,a0			;behind the name entries
	lea	ExCarryBuf(a4),a1
	add.w	d0,d5
	lsl.w	#3,d0
	subq.w	#1,d0
exw_carry:
	move.l	(a1)+,(a0)+
	dbf	d0,exw_carry
exw_sum0:

;	set checksum
	lea	EXW_SET(a5),a1
	move.w	d5,d4
	addq.w	#2,d4			;# entries
	move.w	d4,d1
	lsl.w	#5,d1
	bsr	ExSumSet
	lea	EXW_SET(a5),a2
	move.w	d5,d0
	WriteLE_W 2,a2,d0

;- - write it - - - - - - - - - - - - - - - - - - - - - - -

	move.l	XMSDE_ExtKey(a3),d2
	moveq.l	#0,d3
	move.w	XMSDE_ExtOffset(a3),d3
	move.l	d2,XMSDE_Key(a3)
	move.w	d3,XMSDE_Offset(a3)
	bsr	ExWriteSet
	tst.l	d0
	beq	exw_fail
	bra	exw_ok

;- - delete the set - - - - - - - - - - - - - - - - - - - -

exw_delete:
	move.l	XMSDE_Key(a3),d2
	beq	exw_fail
	moveq.l	#0,d3
	move.w	XMSDE_Offset(a3),d3
	move.l	d2,d0
	bsr	ReadDirBlock
	tst.l	d0
	beq	exw_fail
	move.l	d0,a2
	add.w	d3,a2
	moveq.l	#0,d7
	cmp.b	#$83,(a2)
	beq	exw_dload		;a volume label is a single entry
	cmp.b	#$85,(a2)
	bne	exw_fail		;not a set that is in use
	move.b	1(a2),d7		;secondary count: entries - 1
exw_dload:
	addq.w	#1,d7
	move.w	d7,d0
	bsr	LoadEntries
	tst.l	d0
	beq	exw_fail
exw_dloop:
	move.l	d2,d0
	beq	exw_fail
	bsr	ReadDirBlock
	tst.l	d0
	beq	exw_fail
	bsr	BlockChanged
	move.l	d0,a2
	add.w	d3,a2
	bclr	#7,(a2)			;no longer in use
	bsr	NextMSDE
	subq.w	#1,d7
	bne	exw_dloop
exw_ok:
	moveq.l	#TRUE,d7
exw_end:
	move.l	12(a5),d0
	beq	exw_exit		;nobody wanted to know
	move.l	d0,a0
	move.l	d2,(a0)+
	move.w	d3,(a0)
exw_exit:
	move.l	d7,d0
	movem.l	(sp)+,d2-d7/a2-a3
	unlk	a5
	rts
exw_fail:
	moveq.l	#0,d2
	moveq.l	#0,d3
	moveq.l	#FALSE,d7
	bra	exw_end

;--- relocate XMSDE on Disk --------------------------------
; <- struct ExtMSDirEntry *Eintrag, struct DiskKey *target;

MoveXMSDE:
	link.w	a5,#0
	movem.l	d2-d5/a2-a3,-(sp)
	move.l	8(a5),a2		;&ExtMSDirEntry
	move.w	XMSDE_ExtOffset(a2),d3	;source Offset
	move.l	XMSDE_ExtKey(a2),d2	;source Block #
	bne	mxms_1

	move.w	XMSDE_Offset(a2),d3
	move.l	XMSDE_Key(a2),d2	;just the standard entry
mxms_1:
	move.l	12(a5),a0
	move.l	(a0)+,d4		;target Block #
	move.w	(a0),d5			;target Offset
	cmp.w	d3,d5
	bne.s	mxms_2

	cmp.l	d2,d4
	beq.w	mxms_skip		;already there
mxms_2:
	move.l	d2,d0
	beq.w	mxms_end

	bsr	ReadDirBlock
	move.l	d0,a2
	tst.l	d0
	beq.w	mxms_end

	bsr	BlockChanged
	add.w	d3,a2			;&source
mxms_block:
	move.l	d4,d0
	beq.w	mxms_end

	bsr	ReadDirBlock
	move.l	d0,a3
	tst.l	d0
	beq.w	mxms_end

	bsr	BlockChanged
	add.w	d5,a3			;&target
mxms_entry:
	moveq.l	#MSDE_Sizeof/8,d0
mxms_eloop:
	move.l	(a2)+,(a3)+		;move 1 entry
	move.l	(a2)+,(a3)+
	subq.w	#1,d0
	bgt.s	mxms_eloop

	move.b	#MSDEB_DELETED,-MSDE_Sizeof(a2)	;free old entry
	move.l	8(a5),a0
	cmp.w	XMSDE_Offset(a0),d3
	bne.s	mxms_3

	cmp.l	XMSDE_Key(a0),d2
	beq.s	mxms_ready		;all done
mxms_3:
	add.w	#MSDE_Sizeof,d3
	cmp.w	BlockSize(a4),d3
	bcs.s	mxms_4			;source: go on in same..

	moveq.l	#0,d3
	move.l	d2,d0
	bsr	NextBlock
	move.l	d0,d2
	beq.w	mxms_end

	bsr	ReadDirBlock
	move.l	d0,a2			;..or next block
	tst.l	d0
	beq.w	mxms_end

	bsr	BlockChanged
mxms_4:
	add.w	#MSDE_Sizeof,d5
	cmp.w	BlockSize(a4),d5
	bcs.s	mxms_entry		;target: go on in same..

	moveq.l	#0,d5
	move.l	d4,d0
	bsr	NextBlock
	move.l	d0,d4
	bra.s	mxms_block		;..or next block

mxms_skip:
	move.l	XMSDE_Key(a2),d4
	move.w	XMSDE_Offset(a2),d5
	bra.s	mxms_cont

mxms_ready:
	move.l	8(a5),a2		;&XMSDE
	move.l	XMSDE_Key(a2),d2
	move.w	XMSDE_Offset(a2),d3	;old position
	move.l	d4,XMSDE_Key(a2)
	move.w	d5,XMSDE_Offset(a2)	;new position
	tst.l	XMSDE_ExtKey(a2)
	beq.s	mxms_5

	move.l	12(a5),a0
	move.l	(a0)+,XMSDE_ExtKey(a2)
	move.w	(a0),XMSDE_ExtOffset(a2) ;extension new position
mxms_5:
	move.l	VolumeNode(a4),a0
	add.w	#XDOL_XLockList,a0
mxms_lockloop:
	move.l	(a0),a0
	tst.l	(a0)
	beq.s	mxms_cont		;if present,..

	cmp.l	XL_Key(a0),d2		;..do correct open XLock..
	bne.s	mxms_lockloop

	cmp.w	XL_Offset(a0),d3	;..on this..
	bne.s	mxms_lockloop

	add.w	#XMSDE_Key,a2
	add.w	#XL_Key,a0
	move.l	(a2)+,(a0)+
	move.l	(a2)+,(a0)+
	move.l	(a2),(a0)		;..entry
mxms_cont:
	add.w	#MSDE_Sizeof,d5
	cmp.w	BlockSize(a4),d5
	bcs.s	mxms_6			;export new pos in same..

	moveq.l	#0,d5
	move.l	d4,d0
	bsr	NextBlock
	move.l	d0,d4			;..or next Block
mxms_6:
	move.l	12(a5),a0
	move.l	d4,(a0)+
	move.w	d5,(a0)
mxms_end:
	movem.l	(sp)+,d2-d5/a2-a3
	unlk	a5
	rts

;--- write (extended) dir entry ----------------------------
; a0 <- &Xlock

DeleteXLock:
	move.l	a2,-(sp)
	lea	XL_MSDE(a0),a2		;&XMSDE
	move.b	(a2),-(sp)
	move.b	#MSDEB_DELETED,(a2)
	clr.l	-(sp)
	move.l	a2,-(sp)
	bsr	WriteXMSDE
	addq.l	#8,sp
	move.b	(sp)+,d1
	tst.l	d0
	bne.s	dxl_end
	move.b	d1,(a2)			;still there
	tst.w	ErrorNum(a4)
	bne.s	dxl_end
	move.w	#225,ErrorNum(a4)
dxl_end:
	move.l	(sp)+,a2
	rts

;--- read all blocks of successive dir entries -------------
; They are in the buffers before the first one changes.
; d2/d3 <- Block # and Offset of the first one, d0.w <- number of entries
; d0 -> BOOL ok (or ErrorNum set)

LoadEntries:
	movem.l	d2-d4,-(sp)
	move.w	d0,d4
lde_block:
	move.l	d2,d0
	beq.s	lde_end			;end of dir
	bsr	ReadDirBlock
	tst.l	d0
	beq.s	lde_end
	move.w	d4,d0
	lsl.w	#5,d0
	add.w	d3,d0
	cmp.w	BlockSize(a4),d0
	bls.s	lde_ok			;the last one is in this block
lde_entry:
	subq.w	#1,d4
	bsr	NextMSDE
	tst.w	d3
	bne.s	lde_entry
	bra.s	lde_block
lde_ok:
	moveq.l	#TRUE,d0
lde_end:
	movem.l	(sp)+,d2-d4
	rts

;--- entries of an exFAT set other than stream and name ----
; a0 <- struct ExtMSDirEntry *entry;
; d0 -> number of entries copied to ExCarryBuf, -1 on failure

ExGetExtras:
	movem.l	d2-d6/a2,-(sp)
	moveq.l	#-1,d6
	move.l	XMSDE_Key(a0),d2
	beq	exg_end
	moveq.l	#0,d3
	move.w	XMSDE_Offset(a0),d3
	move.l	d2,d0
	bsr	ReadDirBlock
	tst.l	d0
	beq	exg_end
	move.l	d0,a2
	moveq.l	#0,d4
	move.b	1(a2,d3.l),d4		;secondary count
	moveq.l	#0,d5			;entries copied
exg_loop:
	subq.w	#1,d4
	bmi	exg_done
	bsr	NextMSDE
	move.l	d2,d0
	beq	exg_end
	bsr	ReadDirBlock
	tst.l	d0
	beq	exg_end
	move.l	d0,a2
	add.w	d3,a2
	cmp.b	#$c0,(a2)
	beq	exg_loop
	cmp.b	#$c1,(a2)
	beq	exg_loop
	cmp.w	#16,d5
	bcc	exg_end			;more than ExCarryBuf holds
	move.w	d5,d0
	lsl.w	#5,d0
	lea	ExCarryBuf(a4),a1
	add.w	d0,a1
	moveq.l	#8-1,d0
exg_copy:
	move.l	(a2)+,(a1)+
	dbf	d0,exg_copy
	addq.w	#1,d5
	bra	exg_loop
exg_done:
	move.l	d5,d6
exg_end:
	move.l	d6,d0
	movem.l	(sp)+,d2-d6/a2
	rts

;--- free the allocations of the entries in ExCarryBuf -----
; Only benign secondary entries with AllocationPossible own clusters.
; d0 <- number of entries

ExFreeExtras:
	movem.l	d2-d6/a2,-(sp)
	move.w	d0,d6
	lea	ExCarryBuf(a4),a2
	bra	exf_next
exf_loop:
	moveq.l	#$e0,d0
	and.b	(a2),d0
	cmp.b	#$e0,d0
	bne	exf_skip		;not a benign secondary entry
	btst	#0,1(a2)
	beq	exf_skip		;no allocation
	ReadLE_L 20,a2,d2,d1		;FirstCluster
	cmp.l	LastCluster(a4),d2
	bhi	exf_skip
	subq.l	#2,d2
	bcs	exf_skip		;not in the heap
	addq.l	#2,d2
	btst	#1,1(a2)
	bne	exf_run
	move.l	d2,d0
	bsr	FreeChain
	bra	exf_skip
exf_run:
	ReadLE_L 24,a2,d0,d1		;DataLength
	ReadLE_L 28,a2,d1,d4
	bsr	ExClusters
	move.l	d0,d3			;clusters in the run
	beq	exf_skip
	move.l	LastCluster(a4),d0
	sub.l	d2,d0
	bcs	exf_skip
	addq.l	#1,d0
	cmp.l	d3,d0
	bcs	exf_skip		;run reaches beyond the heap
	move.l	FreeClusters(a4),d4
	move.l	NextFreeCluster(a4),d5
	tst.l	d5
	beq	exf_hint
	cmp.l	d2,d5
	bls	exf_bit
exf_hint:
	move.l	d2,d5
exf_bit:
	move.l	d2,d0
	bsr	ExBitClear
	tst.l	d0
	beq	exf_count
	addq.l	#1,d4
	addq.l	#1,d2
	subq.l	#1,d3
	bne	exf_bit
exf_count:
	move.l	d4,FreeClusters(a4)
	move.l	d5,NextFreeCluster(a4)
exf_skip:
	add.w	#32,a2
exf_next:
	dbf	d6,exf_loop
	movem.l	(sp)+,d2-d6/a2
	rts

; a0 -> 11-byte short name; checksum -> d0.b. Advances a0; clears d1.
; Keep the read and write checksum algorithms identical without extra calls.
LFN_CHECKSUM macro
	move.b	(a0)+,d0
	moveq.l	#5,d1
lfnc_loop\@:
	ror.b	#1,d0
	add.b	(a0)+,d0
	ror.b	#1,d0
	add.b	(a0)+,d0		;checksum for extended entries
	subq.w	#1,d1
	bgt.s	lfnc_loop\@

	endm

; d0.b = FAT attributes (consumed); d1 = DOS protection bits.
FAT_TO_DOS_PROTECTION macro
	moveq.l	#0,d1
	lsr.b	#1,d0			;"read only"..
	bcc.s	fdp_hidden\@

	moveq.l	#5,d1			;..-> no writing or deleting
fdp_hidden\@:
	lsr.b	#1,d0			;"hidden"
	bcc.s	fdp_system\@

	or.b	#$80,d1
fdp_system\@:
	lsr.b	#1,d0			;"system"..
	bcc.s	fdp_archive\@

	or.b	#$20,d1			;..-> "pure"
fdp_archive\@:
	lsr.b	#3,d0			;not "changed"..
	bcs.s	fdp_done\@

	or.b	#$10,d1			;..-> "Archive"
fdp_done\@:
	endm

;--- fat95's own exFAT entries ----------------------------
; Vendor extension entries (type E0h) with the GUID below hold what the
; attributes cannot. VendorDefined byte 0 is the kind: 0 holds the
; protection bits (LE long), UID and GID (LE words) and the comment
; length, 1 to 7 hold 13 bytes of the comment each.

EXO_KIND	= 18
EXO_PROT	= 19
EXO_UID		= 23
EXO_GID		= 25
EXO_CLEN	= 27
EXO_TEXT	= 19
EXO_PART	= 13		;comment bytes per entry
MAXCOMMENT	= 79

; <- struct ExtMSDirEntry *entry, struct DiskKey *next entry or 0;

WXU_BUF		= -8*13*2

WriteXMSDE:
	cmp.w	#-2,FATType(a4)
	beq	WriteXMSDEx
WriteXMSDEFat:
	link.w	a5,#WXU_BUF
	movem.l	d2-d5/a2-a3,-(sp)
	move.l	8(a5),a3		;&source
	move.l	XMSDE_ExtKey(a3),d2
	beq.s	wxms_standard

	move.l	a3,a0			;&MSDE_Name
	LFN_CHECKSUM

	move.b	d0,XMSDE_FNCheck(a3)
	moveq.l	#$40,d4
	or.b	XMSDE_ExtNum(a3),d4	;# extensions + start flag
	move.w	XMSDE_ExtOffset(a3),d3
	cmp.b	#MSDEB_DELETED,(a3)
	beq.s	wxms_load		;no name needed

	tst.b	XMSDE_FullName(a3)
	beq.s	wxms_standard		;not shown: leave it on disk

	moveq.l	#0,d0
	move.b	XMSDE_ExtNum(a3),d0
	mulu.w	#13,d0			;units in all entries
	lea	XMSDE_FullName(a3),a0
	lea	WXU_BUF(a5),a1
	bsr	FatLfnUnits
wxms_load:
	moveq.l	#$1f,d0
	and.w	d4,d0
	addq.w	#1,d0			;and the standard entry
	bsr	LoadEntries
	tst.l	d0
	beq.w	wxms_end
	bra.s	wxms_block

wxms_standard:
	moveq.l	#0,d4
	move.l	XMSDE_Key(a3),d2
	move.w	XMSDE_Offset(a3),d3

wxms_block:
	move.l	d2,d0
	beq.w	wxms_end

	bsr	ReadDirBlock
	tst.l	d0
	beq.w	wxms_end

	move.l	d0,a2			;&DiskBlock
	add.w	d3,a2			;&MSDirEntry
	bsr	BlockChanged
wxms_next:
	tst.w	d4
	beq.w	wxms_norm		;standard entry last

	cmp.b	#MSDEB_DELETED,(a3)
	beq.w	wxms_deleted

	move.b	d4,(a2)			;ext #
	and.w	#$1f,d4			;reset start flag $40
	move.b	#$0f,MSDE_Flags(a2)	;ID
	clr.b	MSDE_unused1(a2)
	move.b	XMSDE_FNCheck(a3),MSDE_CheckSum(a2)
	clr.w	MSDE_1L(a2)		;no Cluster chain
	lea	WXU_BUF(a5),a0
	move.w	d4,d0
	subq.w	#1,d0
	mulu.w	#13*2,d0
	add.w	d0,a0			;&source units of this entry
	bsr	PutLfnUnits
	bra.s	wxms_bready

wxms_deleted:
	and.w	#$1f,d4			;reset Start Flag $40
	move.b	#MSDEB_DELETED,(a2)	;delete exts together with..
	bra.s	wxms_bready		;..standard entry

wxms_norm:
	move.l	d2,XMSDE_Key(a3)
	move.w	d3,XMSDE_Offset(a3)	;remember standard entry pos
	move.l	a3,a0			;copy..
	move.l	a2,a1
	bsr	RCopyMSDE		;..Standard entry last

wxms_bready:
	add.w	#MSDE_Sizeof,a2
	bsr	NextMSDE
	subq.w	#1,d4
	bmi.s	wxms_update

	tst.w	d3
	bne.w	wxms_next		;on in same Disk Block
wxms_update:
	tst.w	d4
	bpl.w	wxms_block
wxms_end:
	move.l	12(a5),d0
	beq.s	wxms_exit		;nobody wanted to know...

	move.l	d0,a0
	move.l	d2,(a0)+
	move.w	d3,(a0)
wxms_exit:
	tst.w	d4
	smi	d0			;all written?
	ext.w	d0
	ext.l	d0
	movem.l	(sp)+,d2-d5/a2-a3
	unlk	a5
	rts

; a2 <- entry, a1 <- 13 units of a name portion (host order)

GetLfnUnits:
	movem.l	d0-d1/a0-a1,-(sp)
	lea	1(a2),a0
	moveq.l	#5-1,d1
	bsr.s	glu_run
	lea	14(a2),a0
	moveq.l	#6-1,d1
	bsr.s	glu_run
	lea	28(a2),a0
	moveq.l	#2-1,d1
	bsr.s	glu_run
	movem.l	(sp)+,d0-d1/a0-a1
	rts
glu_run:
	ReadLE_W 0,a0,d0
	move.w	d0,(a1)+
	addq.l	#2,a0
	dbf	d1,glu_run
	rts

; a2 <- extended entry, d0 <- 2 * the index of its first unit;
; Z -> its part of the name differs from WantedName. Registers kept.

LfnDiffers:
	movem.l	d0-d3/a0-a1/a6,-(sp)
	move.l	WantedName(a4),a6
	cmp.l	WantedStart(a4),a6
	beq.s	lfd_units
	bsr	ExWantedUnits
lfd_units:
	lea	WantedUp(a4),a1
	add.w	d0,a1
	lsr.w	#1,d0
	move.w	WantedCount(a4),d2
	sub.w	d0,d2			;wanted units from here on
	bmi.s	lfd_same		;behind the end of the name
	lea	1(a2),a0
	moveq.l	#13,d3
lfd_loop:
	ReadLE_W 0,a0,d0
	addq.l	#2,a0
	subq.w	#1,d2
	bmi.s	lfd_last
	move.w	(a1)+,d1
	cmp.w	d1,d0
	beq.s	lfd_next
	tst.w	d0
	beq.s	lfd_end			;shorter
	bsr	UpperUnit
	cmp.w	d1,d0
	bne.s	lfd_differ
lfd_next:
	subq.w	#1,d3
	beq.s	lfd_full
	cmp.w	#13-5,d3
	bne.s	lfd_gap
	addq.l	#14-11,a0
lfd_gap:
	cmp.w	#2,d3
	bne.s	lfd_loop
	addq.l	#28-26,a0
	bra.s	lfd_loop
lfd_full:
	btst	#6,(a2)
	beq.s	lfd_same
	tst.w	d2
	beq.s	lfd_same
	bra.s	lfd_differ		;the last part, but more is wanted
lfd_last:
	tst.w	d0
	bne.s	lfd_differ		;longer
lfd_same:
	moveq.l	#1,d0
	bra.s	lfd_end
lfd_differ:
	moveq.l	#0,d0
lfd_end:
	movem.l	(sp)+,d0-d3/a0-a1/a6
	rts

; a0 <- 13 units of a name portion (host order), a2 <- entry

PutLfnUnits:
	movem.l	d0-d1/a0-a1,-(sp)
	lea	1(a2),a1
	moveq.l	#5-1,d1
	bsr.s	plu_run
	lea	14(a2),a1
	moveq.l	#6-1,d1
	bsr.s	plu_run
	lea	28(a2),a1
	moveq.l	#2-1,d1
	bsr.s	plu_run
	movem.l	(sp)+,d0-d1/a0-a1
	rts
plu_run:
	move.w	(a0)+,d0
	WriteLE_W 0,a1,d0
	addq.l	#2,a1
	dbf	d1,plu_run
	rts

; a0 <- name, a1 <- buffer, d0.w <- number of units to fill;
; the units of the name, a terminator, then $ffff; registers kept

FatLfnUnits:
	movem.l	d0-d4/a0-a1/a6,-(sp)
	exg	a0,a1			;a1 = name, a0 = buffer
	move.w	d0,d3
	moveq.l	#0,d4			;no pending low surrogate
	move.l	CodePage(a4),a6
fl_loop:
	subq.w	#1,d3
	bmi.s	fl_end
	tst.w	d4
	bne.s	fl_unit
	tst.b	(a1)
	beq.s	fl_term
fl_unit:
	bsr	ExNextUnit
	move.w	d0,(a0)+
	bra.s	fl_loop
fl_term:
	clr.w	(a0)+			;terminator..
	moveq.l	#-1,d2
fl_pad:
	subq.w	#1,d3
	bmi.s	fl_end
	move.w	d2,(a0)+		;..and padding
	bra.s	fl_pad
fl_end:
	movem.l	(sp)+,d0-d4/a0-a1/a6
	rts

;--- read (extended) dir entry -----------------------------
; <- struct DiskKey *location, struct ExtMSDirEntry *target;
; -> BOOL ok;
; ReadWanted is for the search of WantedName. It passes over deleted
; entries and returns -1 for an entry with another long name, which it
; leaves out.

RXU_BUF		= -8*13*2

ReadWanted:
	link.w	a5,#RXU_BUF
	movem.l	d2-d5/a2-a3,-(sp)
	moveq.l	#1,d5			;compare the name
	tst.l	WantedName(a4)
	bne.s	rxms_start
	moveq.l	#0,d5
	bra.s	rxms_start

ReadXMSDE:
	cmp.w	#-2,FATType(a4)
	beq	ReadXMSDEx
ReadXMSDEf:				;FAT only
	link.w	a5,#RXU_BUF
	movem.l	d2-d5/a2-a3,-(sp)
	moveq.l	#0,d5			;read every name
rxms_start:
	move.l	12(a5),a3		;&target
	move.l	8(a5),a0		;&DiskKey
	move.l	(a0)+,d2
	move.w	(a0),d3			;old position
	clr.l	XMSDE_ExtKey(a3)
	clr.w	XMSDE_FNLength(a3)	;including XMSDE_FullName[0]
	moveq.l	#-1,d4			;"nothing found yet"
rxms_loop:
	move.l	d2,d0
	beq.w	rxms_error		;end of dir

	bsr	ReadDirBlock
	tst.l	d0
	beq.w	rxms_error

	move.l	d0,a2			;&Block
	add.w	d3,a2			;&MSDirEntry
rxms_next:
	move.b	(a2),d0
	beq	rxms_normal		;an unused,..

	cmp.b	#MSDEB_DELETED,d0
	beq	rxms_deleted		;..deleted or..

	moveq.l	#$3f,d1
	and.b	MSDE_Flags(a2),d1
	cmp.b	#$0f,d1
	bne	rxms_normal		;..standard entry

;- - an extended entry - - - - - - - - - - - - - - - - - - -

;rxms_extended:
	btst	#6,d0
	beq.s	rxms_xcont		;continued extension

	tst.w	d4
	bpl	rxms_faulty		;2 start entries??

	moveq.l	#$1f,d4
	and.b	d0,d4
	move.b	d4,XMSDE_ExtNum(a3)	;start index,..
	move.l	d2,XMSDE_ExtKey(a3)
	move.w	d3,XMSDE_ExtOffset(a3)	;..start ext and..
	move.b	MSDE_CheckSum(a2),XMSDE_FNCheck(a3) ;..checksum
	bra.s	rxms_xread
rxms_xcont:
	subq.w	#1,d4
	cmp.b	d0,d4
	bne	rxms_faulty		;wrong continuation index

	move.b	MSDE_CheckSum(a2),d0
	cmp.b	XMSDE_FNCheck(a3),d0
	bne	rxms_faulty		;wrong continuation checksum
rxms_xread:
	move.w	d4,d0
	subq.w	#1,d0
	bmi	rxms_faulty		;invalid index

	cmp.b	#(XMSDE_VDL-XMSDE_FullName)/13,d0
	bcc.s	rxms_xnext		;Name too long for struct ExtMSDirEntry

	tst.b	d5
	beq.s	rxms_xunits
	bmi.s	rxms_xnext		;another name
	mulu.w	#13*2,d0
	bsr	LfnDiffers
	bne.s	rxms_xnext
	moveq.l	#-1,d5
	bra.s	rxms_xnext
rxms_xunits:
	mulu.w	#13*2,d0
	lea	RXU_BUF(a5),a1
	add.l	d0,a1			;&target unit portion
	bsr	GetLfnUnits
rxms_xnext:
	add.w	#MSDE_Sizeof,a2
	bsr	NextMSDE
	tst.w	d3
	bne.w	rxms_next		;on in same..
	bra.w	rxms_loop		;..or next Block

rxms_deleted:
	tst.b	d5
	beq.s	rxms_normal
	tst.w	d4
	bpl.s	rxms_normal		;ends a faulty extended sequence
	add.w	#MSDE_Sizeof,a2
	bsr	NextMSDE
	move.l	8(a5),a0		;&DiskKey
	move.l	d2,(a0)+
	move.w	d3,(a0)			;the entry starts here or later
	tst.w	d3
	bne.w	rxms_next
	tst.l	d2
	bne.w	rxms_loop
	move.b	#MSDEB_DELETED,(a3)	;the last one of the dir
	bra.s	rxms_done

;- - a standard entry  - - - - - - - - - - - - - - - - - - -

rxms_faulty:
	moveq.l	#0,d4			;an extended entry is no standard entry
rxms_normal:
	move.l	d2,XMSDE_Key(a3)
	move.w	d3,XMSDE_Offset(a3)
	move.l	a2,a0			;copy..
	move.l	a3,a1
	bsr	RCopyMSDE		;..standard entry

	addq.w	#1,d4
	beq.s	rxms_ok			;thats already it

	subq.w	#2,d4
	bne.s	rxms_delete		;faulty extended sequence

	move.l	a3,a0			;&MSDE_Name
	LFN_CHECKSUM

	cmp.b	XMSDE_FNCheck(a3),d0
	beq.s	rxms_named		;..fits standard Name
rxms_delete:
	move.l	8(a5),a0		;&DiskKey
	move.l	(a0)+,d2		;error: return to old position..
	move.w	(a0),d3
	clr.l	XMSDE_ExtKey(a3)	;..and treat like..
	move.b	#MSDEB_DELETED,(a3)	;..deleted
	bra.s	rxms_ok
rxms_named:
	tst.b	d5
	bmi.s	rxms_other
	bne.s	rxms_full		;may be the one: read it in full
	bsr	rxms_conv
rxms_ok:
	bsr	NextMSDE
rxms_done:
	moveq.l	#1,d0			;"OK"

rxms_end:
	move.l	8(a5),a0		;&DiskKey
	move.l	d2,(a0)+
	move.w	d3,(a0)			;new position
	movem.l	(sp)+,d2-d5/a2-a3
	unlk	a5
	rts

rxms_error:
	moveq.l	#0,d0
	bra.s	rxms_end

rxms_full:
	move.l	8(a5),a0		;&DiskKey
	move.l	XMSDE_ExtKey(a3),(a0)+
	move.w	XMSDE_ExtOffset(a3),(a0)
	moveq.l	#0,d5
	bra.w	rxms_start

rxms_other:
	bsr	NextMSDE
	moveq.l	#-1,d0			;"OK, another name"
	bra.s	rxms_end

;- - the long name from the units of all extended entries - -

rxms_conv:
	movem.l	d6-d7/a6,-(sp)
	moveq.l	#0,d5
	move.b	XMSDE_ExtNum(a3),d5
	mulu.w	#13,d5			;units to go
	cmp.w	#(XMSDE_VDL-XMSDE_FullName)/13*13,d5
	bhi.s	rxcv_none		;some entries were skipped
	lea	RXU_BUF(a5),a0
	lea	XMSDE_FullName(a3),a1
	move.l	InvCodePage(a4),a6
	moveq.l	#0,d7			;no pending high surrogate
rxcv_loop:
	subq.w	#1,d5
	bmi.s	rxcv_end
	moveq.l	#0,d0
	move.w	(a0)+,d0
	beq.s	rxcv_end		;terminator
	bsr	ExAddUnit
	tst.w	d0
	beq.s	rxcv_none		;cannot be shown: short name only
	bra.s	rxcv_loop
rxcv_end:
	tst.w	d7
	bne.s	rxcv_none
	clr.b	(a1)
	move.l	a1,d0
	sub.l	a3,d0
	moveq.l	#XMSDE_FullName,d1
	sub.w	d1,d0
	move.b	d0,XMSDE_FNLength(a3)	;BStr length
	bra.s	rxcv_ret
rxcv_none:
	clr.b	XMSDE_FullName(a3)
	clr.b	XMSDE_FNLength(a3)
rxcv_ret:
	movem.l	(sp)+,d6-d7/a6
	rts

;--- names: characters outside the code page --------------
; Such a character is shown as % and its code point in base 32:
; %880 is U+0100, %90M is U+0416. Code points below
; $800 take 3 digits, below $10000 4, the rest 5; the last digit of
; the longer forms is even. %% is one %. A % that starts no valid escape
; stands for itself; a % of the name shows as %% where it would read as
; an escape or comes before a %.

; a1 <- digit; d0 -> 0..31 or -1; a1 advanced

ExDigit:
	moveq.l	#0,d0
	move.b	(a1)+,d0
	cmp.b	#'0',d0
	bcs	exd_bad
	cmp.b	#'9',d0
	bhi	exd_alpha
	sub.w	#'0',d0
	rts
exd_alpha:
	and.b	#$df,d0
	cmp.b	#'A',d0
	bcs	exd_bad
	cmp.b	#'V',d0
	bhi	exd_bad
	sub.w	#'A'-10,d0
	rts
exd_bad:
	moveq.l	#-1,d0
	rts

; a1 <- text behind a %; d0 -> code point or -1;
; a1 is advanced behind a valid escape only

ExParseEscape:
	movem.l	d2-d5,-(sp)
	move.l	a1,-(sp)
	bsr	ExDigit
	bmi	epe_bad
	move.w	d0,d5
	lsr.w	#2,d5			;digits to follow
	cmp.w	#2,d5
	bcs	epe_bad
	cmp.w	#4,d5
	bhi	epe_bad
	and.l	#3,d0
	move.w	d5,d2
	move.w	d5,d4
	lsl.w	#2,d4
	add.w	d5,d4			;shift of the 1st digit: 5 per digit
	lsl.l	d4,d0
	move.l	d0,d3			;value so far
epe_more:
	subq.w	#5,d4
	bsr	ExDigit
	bmi	epe_bad
	lsl.l	d4,d0
	or.l	d0,d3
	subq.w	#1,d2
	bne	epe_more
	cmp.w	#2,d5
	beq	epe_form
	btst	#0,d3
	bne	epe_bad			;last digit is odd
	lsr.l	#1,d3			;the long forms hold 2*code point
epe_form:
	move.l	#$80,d0
	cmp.w	#2,d5
	beq	epe_range
	move.l	#$800,d0
	cmp.w	#3,d5
	beq	epe_range
	move.l	#$10000,d0
epe_range:
	cmp.l	d0,d3
	bcs	epe_bad			;shorter form exists
	cmp.l	#$110000,d3
	bcc	epe_bad
	cmp.l	#$d800,d3
	bcs	epe_ok
	cmp.l	#$e000,d3
	bcs	epe_bad			;surrogate
	cmp.l	#$fffe,d3
	beq	epe_bad
	cmp.l	#$ffff,d3
	beq	epe_bad
epe_ok:
	move.l	d3,d0
	addq.l	#4,sp
	movem.l	(sp)+,d2-d5
	rts
epe_bad:
	move.l	(sp)+,a1
	moveq.l	#-1,d0
	movem.l	(sp)+,d2-d5
	rts

; d0 <- code point from $80; a1 <-> end of the name, a3 <- entry;
; d0 -> 0: it does not fit the name, else the escape is written

ExPutEscape:
	movem.l	d1-d4,-(sp)
	move.l	d0,d2
	moveq.l	#3,d3			;digits behind the %
	moveq.l	#10,d1			;shift of the 1st digit
	cmp.l	#$800,d2
	bcs	epc_room
	moveq.l	#4,d3
	moveq.l	#15,d1
	cmp.l	#$10000,d2
	bcs	epc_long
	moveq.l	#5,d3
	moveq.l	#20,d1
epc_long:
	add.l	d2,d2			;the last digit is even: 2*code point
epc_room:
	move.w	d3,d0
	addq.w	#1,d0			;with the %
	bsr	ExRoom
	bcc	epc_none
	move.b	EscChar(a4),(a1)+
	move.w	d3,d4
	subq.w	#1,d4
	lsl.w	#2,d4			;class of the 1st digit: 8, 12, 16
epc_digit:
	move.l	d2,d0
	lsr.l	d1,d0
	add.w	d4,d0
	moveq.l	#0,d4
	and.w	#31,d0
	add.b	#'0',d0
	cmp.b	#'9',d0
	bls	epc_store
	addq.b	#7,d0
epc_store:
	move.b	d0,(a1)+
	subq.w	#5,d1
	subq.w	#1,d3
	bne	epc_digit
	moveq.l	#1,d0
	bra	epc_end
epc_none:
	moveq.l	#0,d0
epc_end:
	movem.l	(sp)+,d1-d4
	rts

; d0.w <- bytes to add at a1; a3 <- entry; cs: they fit the name, d1 kept

ExRoom:
	movem.l	d1,-(sp)
	move.l	a1,d1
	sub.l	a3,d1
	add.w	d0,d1
	cmp.w	#XMSDE_FullName+MAXNAMELEN+1,d1
	movem.l	(sp)+,d1
	rts

; d0.w <- UTF-16 code unit; d7 <-> pending high surrogate in the low
; word, offset from a3 of a % that waits for the text behind it in the
; high word, or 0; a1 <-> end of the name, a3 <- entry,
; a6 <- InvCodePage or 0; d0 -> 0: the name cannot be shown

ExAddUnit:
	movem.l	d1-d2/a0,-(sp)
	and.l	#$ffff,d0
	move.l	d0,d2
	tst.l	d7
	bne	eau_wait		;a surrogate or a % waits
	cmp.w	#$d800,d2
	bcs	eau_char
	cmp.w	#$e000,d2
	bcc	eau_char
	cmp.w	#$dc00,d2
	bcc	eau_bad			;low surrogate first
	move.w	d2,d7			;wait for the low one
	bra	eau_ok
eau_second:
	cmp.w	#$dc00,d2
	bcs	eau_bad
	cmp.w	#$e000,d2
	bcc	eau_bad
	moveq.l	#0,d0
	move.w	d7,d0
	sub.w	#$d800,d0
	lsl.l	#8,d0
	lsl.l	#2,d0
	sub.w	#$dc00,d2
	add.l	d2,d0
	add.l	#$10000,d0
	moveq.l	#0,d7
	bra	eau_esc
eau_char:
	tst.w	d2
	beq	eau_bad
	cmp.w	#$fffe,d2
	bcc	eau_bad
	move.l	a6,d1
	beq	eau_latin
	moveq.l	#0,d1
	move.w	d2,d1
	lsr.w	#8,d1
	move.b	(a6,d1.l),d1		;page of the high byte
	beq	eau_unit
	lsl.w	#8,d1
	move.b	d2,d1
	move.b	(a6,d1.l),d1
	beq	eau_unit
	cmp.b	#'_',d1
	bne	eau_put			;an unused slot holds '_' as well
	move.l	CodePage(a4),a0
	move.w	d2,d1
	lsr.w	#8,d1
	cmp.b	$be(a0),d1		;the table entry of '_'
	bne	eau_unit
	cmp.b	$bf(a0),d2
	bne	eau_unit
	moveq.l	#'_',d1
	bra	eau_put
eau_latin:
	cmp.w	#$100,d2
	bcc	eau_unit
	move.b	d2,d1
eau_put:
	moveq.l	#1,d0
	bsr	ExRoom
	bcc	eau_bad
	move.b	d1,(a1)+
	cmp.b	EscChar(a4),d1
	bne	eau_end			;d0 = 1 from ExRoom
	move.l	a1,d2			;a % waits for the text behind it
	sub.l	a3,d2
	subq.w	#1,d2
	swap	d7
	move.w	d2,d7
	swap	d7
	bra	eau_end
eau_unit:
	move.l	d2,d0
eau_esc:
	cmp.l	#$80,d0
	bcs	eau_bad
	tst.b	EscChar(a4)
	beq	eau_under		;Control -n: no escapes
	bsr	ExPutEscape
	bra	eau_end
eau_under:
	moveq.l	#'_',d1
	bra	eau_put
eau_ok:
	moveq.l	#1,d0
	bra	eau_end
eau_bad:
	moveq.l	#0,d0
eau_end:
	movem.l	(sp)+,d1-d2/a0
	rts
eau_wait:
	cmp.l	#$ffff,d7
	bls	eau_second		;only a high surrogate
	movem.l	(sp)+,d1-d2/a0
	move.l	d7,-(sp)		;the waiting % in the high word
	and.l	#$ffff,d7
	bsr	ExAddUnit		;the unit itself
	movem.l	d1-d2/a0,-(sp)
	tst.w	d0
	beq	eaw_end
	move.w	12(sp),d1		;offset of the waiting %
	lea	(a3,d1.w),a0
	clr.b	(a1)
	move.b	1(a0),d2
	cmp.b	EscChar(a4),d2
	beq	eaw_double
	move.l	a1,d2
	lea	1(a0),a1
	bsr	ExParseEscape
	move.l	d2,a1
	tst.l	d0
	bpl	eaw_double		;the text behind it reads as an escape
	sub.l	a0,d2
	cmp.w	#6,d2
	bcc	eaw_ok			;5 bytes behind it: a % of its own
	cmp.l	#$ffff,d7
	bhi	eaw_ok			;a later % waits instead
	swap	d7
	move.w	d1,d7			;still waiting
	swap	d7
	bra	eaw_ok
eaw_double:
	moveq.l	#1,d0
	bsr	ExRoom
	bcc	eaw_bad
	move.l	a1,d2
eaw_shift:
	move.b	-(a1),1(a1)
	cmp.l	a1,a0
	bne	eaw_shift
	move.l	d2,a1
	addq.l	#1,a1
	cmp.l	#$ffff,d7
	bls	eaw_ok
	add.l	#$10000,d7		;a later % moved by one
eaw_ok:
	moveq.l	#1,d0
	bra	eaw_end
eaw_bad:
	moveq.l	#0,d0
eaw_end:
	movem.l	(sp)+,d1-d2/a0
	addq.l	#4,sp
	rts

; a1 <-> next character of the name, a6 <- CodePage or 0;
; d4 <-> pending low surrogate or 0; d0 -> UTF-16 code unit

ExNextUnit:
	move.l	d1,-(sp)
	tst.w	d4
	beq	enu_new
	moveq.l	#0,d0
	move.w	d4,d0
	moveq.l	#0,d4
	bra	enu_end
enu_new:
	moveq.l	#0,d1
	move.b	(a1)+,d1
	cmp.b	EscChar(a4),d1
	bne	enu_plain
	cmp.b	(a1),d1
	beq	enu_pair
	bsr	ExParseEscape
	tst.l	d0
	bmi	enu_plain		;a % of its own
	cmp.l	#$10000,d0
	bcs	enu_end
	sub.l	#$10000,d0
	move.w	d0,d4
	and.w	#$3ff,d4
	or.w	#$dc00,d4		;low surrogate for later
	lsr.l	#8,d0
	lsr.l	#2,d0
	or.w	#$d800,d0
	bra	enu_end
enu_pair:
	addq.l	#1,a1			;%% is one %
enu_plain:
	move.l	a6,d0
	bne	enu_table
	moveq.l	#0,d0
	move.b	d1,d0
	bra	enu_end
enu_table:
	add.w	d1,d1
	moveq.l	#0,d0
	move.b	(a6,d1.w),d0		;Unicode char of the codepage
	lsl.w	#8,d0
	move.b	1(a6,d1.w),d0
enu_end:
	move.l	(sp)+,d1
	rts

; a0 <- name; d0 -> its length in UTF-16 units

ExCountUnits:
	movem.l	d1-d2/a1,-(sp)
	move.b	EscChar(a4),d2
	move.l	a0,a1
	moveq.l	#0,d1
ecnt_loop:
	move.b	(a1)+,d0
	beq	ecnt_end
	addq.w	#1,d1
	cmp.b	d2,d0
	bne	ecnt_loop
	cmp.b	(a1),d0
	beq	ecnt_pair
	bsr	ExParseEscape
	tst.l	d0
	bmi	ecnt_loop
	cmp.l	#$10000,d0
	bcs	ecnt_loop
	addq.w	#1,d1			;a surrogate pair
	bra	ecnt_loop
ecnt_pair:
	addq.l	#1,a1			;%% is one %
	bra	ecnt_loop
ecnt_end:
	moveq.l	#0,d0
	move.w	d1,d0
	movem.l	(sp)+,d1-d2/a1
	rts

; a0 <- name; d0 -> 1 when it holds a char exFAT does not allow, else 0

ExBadName:
	movem.l	d4/a0-a1/a6,-(sp)
	move.l	a0,a1
	move.l	CodePage(a4),a6
	moveq.l	#0,d4			;no pending low surrogate
	cmp.b	#'.',(a0)
	bne	ebn_loop
	tst.b	1(a0)
	beq	ebn_bad			;"."
	cmp.b	#'.',1(a0)
	bne	ebn_loop
	tst.b	2(a0)
	beq	ebn_bad			;".."
ebn_loop:
	tst.w	d4
	bne	ebn_unit
	tst.b	(a1)
	beq	ebn_ok
ebn_unit:
	bsr	ExNextUnit
	cmp.w	#$20,d0
	bcs	ebn_bad			;control char
	cmp.w	#$80,d0
	bcc	ebn_loop
	lea	ebn_chars(pc),a0
ebn_scan:
	tst.b	(a0)
	beq	ebn_loop
	cmp.b	(a0)+,d0
	bne	ebn_scan
ebn_bad:
	moveq.l	#1,d0
	bra	ebn_end
ebn_ok:
	moveq.l	#0,d0
ebn_end:
	movem.l	(sp)+,d4/a0-a1/a6
	rts

ebn_chars:
	dc.b	'"*/:<>?',$5c,'|',0
	even

; a0 <- typed name (ends at 0 or /), a1 <- entry; its long name and
; length become the text a listing shows for the same units, or the
; typed text when that cannot be shown; registers kept

ExShowName:
	movem.l	d0-d7/a0-a3/a6,-(sp)
	move.l	a1,a3
	move.l	a0,a2			;typed text
	lea	XMSDE_FullName(a3),a1
	moveq.l	#0,d4			;pending low surrogate
	moveq.l	#0,d7			;pending high surrogate, waiting %
esn_loop:
	tst.w	d4
	bne	esn_unit
	move.b	(a2),d0
	beq	esn_done
	cmp.b	#'/',d0
	beq	esn_done
esn_unit:
	exg	a1,a2
	move.l	CodePage(a4),a6
	bsr	ExNextUnit
	exg	a1,a2
	move.l	InvCodePage(a4),a6
	bsr	ExAddUnit
	tst.w	d0
	bne	esn_loop
esn_typed:
	move.l	(8*4)(sp),a2		;cannot be shown: the typed text
	lea	XMSDE_FullName(a3),a1
esn_copy:
	move.b	(a2)+,d0
	beq	esn_end
	cmp.b	#'/',d0
	beq	esn_end
	move.b	d0,(a1)+
	bra	esn_copy
esn_done:
	tst.w	d7
	bne	esn_typed		;a high surrogate alone
esn_end:
	clr.b	(a1)
	move.l	a1,d0
	sub.l	a3,d0
	sub.w	#XMSDE_FullName,d0
	move.b	d0,XMSDE_FNLength(a3)	;BStr length
	movem.l	(sp)+,d0-d7/a0-a3/a6
	rts

; a0 <- C string whose every % stands for itself; a % that would read
; as an escape or comes before a % is doubled in place;
; a0 -> behind the 0; d0/a1 changed

ExShowPct:
	move.l	d2,-(sp)
	move.b	EscChar(a4),d2
esp_loop:
	move.b	(a0)+,d0
	beq	esp_end
	cmp.b	d2,d0
	bne	esp_loop
	cmp.b	(a0),d0
	beq	esp_double
	move.l	a0,a1
	bsr	ExParseEscape
	tst.l	d0
	bmi	esp_loop
esp_double:
	move.l	a0,a1
esp_find:
	tst.b	(a1)+
	bne	esp_find
esp_shift:
	move.b	-(a1),1(a1)
	cmp.l	a1,a0
	bne	esp_shift
	move.b	d2,(a0)+
	bra	esp_loop
esp_end:
	move.l	(sp)+,d2
	rts

; NameCompare up-case routine, suffix: the routines below for one fold

; a0 <- disk name behind its first different byte, a1 <- wanted name
; behind its one, a2 <- start of the disk name, a6 <- start of the
; wanted name; d0 -> 1 when both mean the same characters up to case
; (the wanted name ends at 0 or /)

NameCompare	macro
ExSameRest\2:
	movem.l	d2-d4/a3,-(sp)
	move.b	EscChar(a4),d4
	moveq.l	#1,d2			;bytes to go back
	move.l	a0,a3
	subq.l	#1,a3			;the different byte
esr_find\2:
	cmp.l	a2,a3
	beq	esr_here\2
	addq.l	#1,d2
	cmp.b	-(a3),d4
	beq	esr_pct\2
	cmp.w	#6,d2
	bcs	esr_find\2
	bra	esr_here\2
esr_pct\2:
	move.l	a3,d3
esr_run\2:
	cmp.l	a2,a3
	beq	esr_first\2
	cmp.b	-(a3),d4
	beq	esr_run\2
	addq.l	#1,a3
esr_first\2:
	sub.l	a3,d3			;% before it in the run
	add.l	d3,a3
	btst	#0,d3
	bne	esr_here\2		;it ends a %%
	cmp.w	#2,d2
	beq	esr_units\2		;the class digit differs
	move.l	a1,d3
	lea	1(a3),a1
	bsr	ExDigit			;class digit
	move.l	d3,a1
	lsr.w	#2,d0
	subq.w	#2,d0
	cmp.w	#2,d0
	bhi	esr_here\2		;a % of its own
	addq.w	#4,d0			;bytes of the escape
	cmp.w	d2,d0
	bcc	esr_units\2		;the difference is inside it
esr_here\2:
	moveq.l	#1,d2
	move.b	-1(a0),d0
	move.b	-1(a1),d3
	bmi	esr_units\2		;a byte from $80
	tst.b	d0
	bmi	esr_units\2
	cmp.b	d4,d0
	beq	esr_units\2
	cmp.b	d4,d3
	beq	esr_units\2
	moveq.l	#0,d0
	bra	esr_end\2
esr_units\2:
	bsr	ExSameUnits\2
esr_end\2:
	movem.l	(sp)+,d2-d4/a3
	rts

; ExSameRest\2 from d2 bytes back; d2-d3/a3 are free

ExSameUnits\2:
	movem.l	d1/d4/a0-a1/a6,-(sp)
	sub.l	d2,a0			;disk name
	sub.l	d2,a1			;wanted name
	cmp.l	WantedStart(a4),a6
	beq	esu_ready\2
	bsr	ExWantedUnits\2
esu_ready\2:
	move.l	a1,d0
	sub.l	a6,d0			;offset of the wanted unit
	lea	WantedOff(a4),a3
	moveq.l	#0,d3
esu_find\2:
	cmp.w	WantedCount(a4),d3
	bcc	esu_differ\2
	cmp.b	(a3,d3.w),d0
	beq	esu_found\2
	addq.w	#1,d3
	bra	esu_find\2
esu_found\2:
	lea	WantedUp(a4),a3
	add.w	d3,a3
	add.w	d3,a3
	move.l	a0,a1
	moveq.l	#0,d4			;pending surrogate
	move.l	CodePage(a4),a6
esu_loop\2:
	cmp.w	WantedCount(a4),d3
	bcc	esu_wend\2
	tst.w	d4
	bne	esu_dmore\2
	tst.b	(a1)
	beq	esu_differ\2		;the disk name is shorter
esu_dmore\2:
	bsr	ExNextUnit
	bsr	\1
	cmp.w	(a3)+,d0
	bne	esu_differ\2
	addq.w	#1,d3
	bra	esu_loop\2
esu_wend\2:
	tst.w	d4
	bne	esu_differ\2
	tst.b	(a1)
	bne	esu_differ\2		;the disk name is longer
	moveq.l	#1,d0
	bra	esu_end\2
esu_differ\2:
	moveq.l	#0,d0
esu_end\2:
	movem.l	(sp)+,d1/d4/a0-a1/a6
	rts

; a6 <- wanted name component (ends at 0 or /); its units in upper case
; and their offsets go to WantedUp/WantedOff; registers kept

ExWantedUnits\2:
	movem.l	d0-d4/a0-a2/a6,-(sp)
	move.l	a6,WantedStart(a4)
	move.l	a6,a1
	move.l	a6,d2
	move.l	CodePage(a4),a6
	lea	WantedOff(a4),a0
	lea	WantedUp(a4),a2
	moveq.l	#0,d3			;units
	moveq.l	#0,d4			;pending surrogate
ewu_loop\2:
	cmp.w	#WANTED_MAX,d3
	bcc	ewu_end\2
	move.l	a1,d1
	sub.l	d2,d1			;offset
	tst.w	d4
	beq	ewu_new\2
	moveq.l	#-1,d1			;a low surrogate starts nothing
	bra	ewu_unit\2
ewu_new\2:
	move.b	(a1),d0
	beq	ewu_end\2
	cmp.b	#'/',d0
	beq	ewu_end\2
ewu_unit\2:
	move.b	d1,(a0,d3.w)
	bsr	ExNextUnit
	bsr	\1
	move.w	d0,(a2)+
	addq.w	#1,d3
	bra	ewu_loop\2
ewu_end\2:
	move.w	d3,WantedCount(a4)
	movem.l	(sp)+,d0-d4/a0-a2/a6
	rts
	endm

	NameCompare	UpperUnit	;FAT: built-in rules

; d0 <- UTF-16 code unit; d0 -> its upper case form; registers kept

UpperUnit:
	movem.l	d1-d2/a0,-(sp)
	and.l	#$ffff,d0
	cmp.w	#'a',d0
	bcs	uu_end			;nothing below maps
	move.w	d0,d1
	lsr.w	#8,d1
	cmp.w	#5,d1
	bls	uu_page
	moveq.l	#6,d1			;units from $0600
uu_page:
	moveq.l	#0,d2
	move.b	uu_pages(pc,d1.w),d2	;first rule of the page
	lea	UpperRules(pc),a0
	add.w	d2,a0
uu_rule:
	move.w	(a0)+,d1		;first unit
	cmp.w	d1,d0
	bcs	uu_end			;the rules are sorted
	move.w	(a0)+,d1		;last unit
	cmp.w	d1,d0
	bhi	uu_next
	move.w	(a0)+,d1		;mode
	move.w	(a0),d2			;delta
	tst.w	d1
	beq	uu_add
	cmp.w	#3,d1
	beq	uu_set
	btst	#0,d0
	beq	uu_even
	cmp.w	#1,d1
	beq	uu_down
	bra	uu_end
uu_even:
	cmp.w	#2,d1
	bne	uu_end
uu_down:
	subq.w	#1,d0
	bra	uu_end
uu_set:
	move.w	d2,d0
	bra	uu_end
uu_add:
	add.w	d2,d0
	bra	uu_end
uu_next:
	addq.l	#4,a0
	bra	uu_rule
uu_end:
	movem.l	(sp)+,d1-d2/a0
	rts

; byte offset of the first rule that can hold a unit of the page
; $00..$05, the last one for all units from $0600

uu_pages:
	dc.b	0,uu_p1-UpperRules,uu_p3-UpperRules,uu_p3-UpperRules
	dc.b	uu_p4-UpperRules,uu_p5-UpperRules,uu_p6-UpperRules
	even

; up-case rules: first unit, last unit, mode, delta.
; Mode 0 adds delta, 1 maps odd units one down, 2 maps even units one
; down, 3 maps the unit to delta. The list ends with $ffff.

UpperRules:
	dc.w	$0061,$007a,0,-32
	dc.w	$00b5,$00b5,3,$039c
	dc.w	$00e0,$00f6,0,-32
	dc.w	$00f8,$00fe,0,-32
	dc.w	$00ff,$00ff,3,$0178
uu_p1:
	dc.w	$0101,$012f,1,0
	dc.w	$0131,$0131,3,$0049
	dc.w	$0133,$0137,1,0
	dc.w	$013a,$0148,2,0
	dc.w	$014b,$0177,1,0
	dc.w	$017a,$017e,2,0
	dc.w	$017f,$017f,3,$0053
uu_p3:
	dc.w	$03ac,$03ac,3,$0386
	dc.w	$03ad,$03af,0,-37
	dc.w	$03b1,$03c1,0,-32
	dc.w	$03c2,$03c2,3,$03a3
	dc.w	$03c3,$03cb,0,-32
	dc.w	$03cc,$03cc,3,$038c
	dc.w	$03cd,$03ce,0,-63
uu_p4:
	dc.w	$0430,$044f,0,-32
	dc.w	$0450,$045f,0,-80
	dc.w	$0461,$0481,1,0
	dc.w	$048b,$04bf,1,0
	dc.w	$04c2,$04ce,2,0
uu_p5:
	dc.w	$04d1,$052f,1,0
	dc.w	$0561,$0586,0,-48
uu_p6:
	dc.w	$1e01,$1e95,1,0
	dc.w	$1ea1,$1eff,1,0
	dc.w	$2170,$217f,0,-16
	dc.w	$24d0,$24e9,0,-26
	dc.w	$ff41,$ff5a,0,-32
	dc.w	$ffff

	NameCompare	ExUpperUnit,X	;exFAT: the volume's table

; a6 <- wanted name component; WantedHash and WantedLen are set. No search
; by hash without the up-case table of the volume, with Control -n, where
; _ stands for more than itself, and for a name that may go on.

ExWantedHash:
	clr.w	WantedLen(a4)
	tst.l	ExUpper(a4)
	beq	ewh_end
	tst.b	EscChar(a4)
	beq	ewh_end
	bsr	ExWantedUnitsX
	move.w	WantedCount(a4),d0
	cmp.w	#WANTED_MAX,d0
	bcc	ewh_end
	move.w	d0,WantedLen(a4)
	beq	ewh_end
	lea	WantedUp(a4),a0
	moveq.l	#0,d1
	subq.w	#1,d0
	movem.l	d2-d3,-(sp)
	moveq.l	#0,d2
ewh_loop:
	move.w	(a0)+,d3
	move.b	d3,d2
	ror.w	#1,d1
	add.w	d2,d1			;low byte..
	lsr.w	#8,d3
	ror.w	#1,d1
	add.w	d3,d1			;..then the high byte
	dbf	d0,ewh_loop
	movem.l	(sp)+,d2-d3
	ror.w	#8,d1
	move.w	d1,WantedHash(a4)
ewh_end:
	rts

;--- exFAT variant of ReadXMSDE, same interface ------------
; Builds the ExtMSDirEntry of the next file or directory entry set;
; volume labels come back as flag $08 entries, everything else is
; skipped. XMSDE_Key/Offset locate the primary entry (type $85),
; XMSDE_SizeHi is the high longword of the size (DataLength), XMSDE_VDL
; and XMSDE_VDLHi hold the ValidDataLength. MSDE_unused1 = 1 marks
; a contiguous object without FAT chain. The short name is blank.
; Names too long for the structure make the object invisible.

RXE_SETBUF	= -19*32

ReadXMSDEx:
	link.w	a5,#RXE_SETBUF
	movem.l	d2-d7/a2-a3,-(sp)
	move.l	12(a5),a3		;&target
	move.l	8(a5),a0		;&DiskKey
	move.l	(a0)+,d2
	move.w	(a0),d3
	clr.l	XMSDE_ExtKey(a3)
	clr.w	XMSDE_FNLength(a3)	;including XMSDE_FullName[0]
rxe_next:
	move.l	d2,d0
	beq	rxe_error		;end of dir
	bsr	ReadDirBlock
	tst.l	d0
	beq	rxe_error
	move.l	d0,a2
	add.w	d3,a2			;&entry
rxe_type:
	move.b	(a2),d0
	beq	rxe_unused
	cmp.b	#$85,d0
	beq	rxe_file
	cmp.b	#$83,d0
	beq	rxe_label
rxe_skip:
	add.w	#MSDE_Sizeof,a2
	bsr	NextMSDE
	tst.w	d3
	bne	rxe_type		;same block
	bra	rxe_next

;- - file or directory - - - - - - - - - - - - - - - - - - -

rxe_file:
	move.w	ExOnlyLen(a4),d0
	beq	rxe_set
	moveq.l	#MSDE_Sizeof,d1
	add.w	d3,d1
	cmp.w	BlockSize(a4),d1
	bcc	rxe_set			;the stream entry is in the next block
	cmp.b	#$c0,32(a2)
	bne	rxe_set
	cmp.b	35(a2),d0
	bne	rxe_skip		;other length
	move.w	36(a2),d0
	cmp.w	WantedHash(a4),d0
	bne	rxe_skip		;other name
rxe_set:
	move.l	d2,XMSDE_Key(a3)
	move.w	d3,XMSDE_Offset(a3)
	moveq.l	#0,d4
	move.b	1(a2),d4		;secondary count
	cmp.b	#2,d4
	bcs	rxe_bad			;needs stream and name
	cmp.b	#18,d4
	bhi	rxe_bad
	moveq.l	#0,d6			;byte offset in set buffer
	move.w	d4,d7			;entries - 1
rxe_copy:
	lea	RXE_SETBUF(a5),a1
	add.w	d6,a1
	moveq.l	#7,d0
rxe_cl:
	move.l	(a2)+,(a1)+
	dbf	d0,rxe_cl
	add.w	#MSDE_Sizeof,d6
	bsr	NextMSDE
	subq.w	#1,d7
	bmi	rxe_check
	tst.w	d3
	bne	rxe_copy		;same block
	move.l	d2,d0
	beq	rxe_bad			;set cut off by end of dir
	bsr	ReadDirBlock
	tst.l	d0
	beq	rxe_error
	move.l	d0,a2
	add.w	d3,a2
	bra	rxe_copy

rxe_bad:
	move.l	XMSDE_Key(a3),d2	;ignore only the primary entry
	move.w	XMSDE_Offset(a3),d3
	bsr	NextMSDE
	bra	rxe_next

;- - verify checksum and structure - - - - - - - - - - - - -

rxe_check:
	lea	RXE_SETBUF(a5),a2
	move.l	a2,a1
	move.w	d6,d1
	bsr	ExSumSet
	ReadLE_W 2,a2,d0
	cmp.w	d0,d5
	bne	rxe_bad			;set checksum
	cmp.b	#$c0,32(a2)
	bne	rxe_bad			;stream extension expected
	moveq.l	#0,d5
	move.b	35(a2),d5		;name length
	beq	rxe_bad
	move.w	d5,d0
	add.w	#14,d0
	divu.w	#15,d0			;# name entries
	addq.w	#1,d0
	sub.w	d0,d4
	bcs	rxe_bad			;fewer entries than name needs
	move.b	d4,XMSDE_Meta(a3)	;# entries behind the names for now

	moveq.l	#MAXNAMELEN,d0
	cmp.w	d0,d5
	bhi	rxe_next		;name too long: object invisible

;- - name - - - - - - - - - - - - - - - - - - - - - - - - -

	lea	XMSDE_FullName(a3),a1
	lea	64(a2),a0		;1. name entry
	move.l	InvCodePage(a4),a6
	move.w	d5,d4			;units to go
	moveq.l	#0,d7			;no pending high surrogate
rxe_nentry:
	cmp.b	#$c1,(a0)+
	bne	rxe_bad
	addq.l	#1,a0			;flags
	moveq.l	#14,d6
rxe_nunit:
	moveq.l	#0,d1
	moveq.l	#0,d0
	move.b	(a0)+,d1
	move.b	(a0)+,d0
	lsl.w	#8,d0
	or.w	d1,d0
	bsr	ExAddUnit
	tst.w	d0
	beq	rxe_next		;name cannot be shown: object invisible
	subq.w	#1,d4
	beq	rxe_nend
	dbf	d6,rxe_nunit
	bra	rxe_nentry
rxe_nend:
	tst.w	d7
	bne	rxe_next		;high surrogate without a low one
	clr.b	(a1)
	move.l	a1,d0
	sub.l	a3,d0
	moveq.l	#XMSDE_FullName,d1
	sub.w	d1,d0
	move.b	d0,XMSDE_FNLength(a3)	;BStr length
	move.l	XMSDE_Key(a3),XMSDE_ExtKey(a3)
	move.w	XMSDE_Offset(a3),XMSDE_ExtOffset(a3)

;- - attributes, times, cluster, size - - - - - - - - - - -

	move.l	#"    ",d0
	move.l	d0,MSDE_Name(a3)	;blank short name
	move.l	d0,MSDE_Name+4(a3)
	move.w	d0,MSDE_Name+8(a3)
	move.b	d0,MSDE_Name+10(a3)
	move.b	4(a2),d0
	and.b	#$37,d0
	move.b	d0,MSDE_Flags(a3)
	moveq.l	#0,d0
	btst	#1,33(a2)
	beq	rxe_f1
	moveq.l	#1,d0			;NoFatChain
rxe_f1:
	move.b	d0,MSDE_unused1(a3)
	move.b	20(a2),MSDE_CMilSecs(a3) ;Create10msIncrement
	move.b	21(a2),XMSDE_MMilSecs(a3) ;LastModified10msIncrement
	ReadLE_W 8,a2,d0
	move.w	d0,MSDE_CTime(a3)
	ReadLE_W 10,a2,d0
	move.w	d0,MSDE_CDate(a3)
	ReadLE_W 18,a2,d0
	move.w	d0,MSDE_ADate(a3)
	ReadLE_W 12,a2,d0
	move.w	d0,MSDE_Time(a3)
	ReadLE_W 14,a2,d0
	move.w	d0,MSDE_Date(a3)
	ReadLE_W 52,a2,d0
	move.w	d0,MSDE_1L(a3)
	ReadLE_W 54,a2,d0
	move.w	d0,MSDE_1H(a3)

	ReadLE_L 60,a2,d5,d1		;DataLength is the size
	ReadLE_L 56,a2,d4,d1
	move.l	d5,XMSDE_SizeHi(a3)
	move.l	d4,MSDE_FSize(a3)
	btst	#4,MSDE_Flags(a3)
	bne	rxe_vset		;a dir is valid up to its size
	ReadLE_L 44,a2,d6,d1		;ValidDataLength
	ReadLE_L 40,a2,d0,d1
	cmp.l	d5,d6
	bhi	rxe_vset		;beyond the size: clamp
	bcs	rxe_vlow
	cmp.l	d4,d0
	bhi	rxe_vset
rxe_vlow:
	move.l	d0,d4
	move.l	d6,d5
rxe_vset:
	move.l	d4,XMSDE_VDL(a3)
	move.l	d5,XMSDE_VDLHi(a3)

;- - fat95's own entries  - - - - - - - - - - - - - - - - -

	tst.b	XMSDE_Meta(a3)
	beq	rxe_done		;none behind the names
	moveq.l	#0,d6
	move.b	XMSDE_Meta(a3),d6
	clr.b	XMSDE_Meta(a3)		;no own entries yet
	moveq.l	#0,d0
	move.b	35(a2),d0
	add.w	#14,d0
	divu.w	#15,d0			;# name entries
	addq.w	#2,d0
	lsl.w	#5,d0
	lea	(a2,d0.w),a0		;&first of them
	moveq.l	#0,d4			;comment parts found, bit per part
	moveq.l	#-1,d5			;comment length, -1 = no own entry yet
	subq.w	#1,d6
rxe_own:
	bsr	ExIsOwn
	bne	rxe_onext
	moveq.l	#0,d0
	move.b	EXO_KIND(a0),d0
	bne	rxe_part
	tst.w	d5
	bpl	rxe_onext		;protection entry seen already
	ReadLE_L EXO_PROT,a0,d7,d1
	move.l	d7,XMSDE_Prot(a3)
	ReadLE_W EXO_UID,a0,d7
	swap	d7
	ReadLE_W EXO_GID,a0,d1
	move.w	d1,d7
	move.l	d7,XMSDE_Owner(a3)
	moveq.l	#0,d5
	move.b	EXO_CLEN(a0),d5
	bra	rxe_onext
rxe_part:
	cmp.b	#7,d0
	bhi	rxe_onext		;not a part fat95 writes
	bset	d0,d4
rxe_onext:
	add.w	#32,a0
	dbf	d6,rxe_own
	tst.w	d5
	bmi	rxe_done		;no protection entry
	moveq.l	#MAXCOMMENT,d0
	cmp.w	d0,d5
	bhi	rxe_nocomm
	moveq.l	#EXO_PART-1,d0
	add.w	d5,d0
	divu.w	#EXO_PART,d0		;# comment parts..
	moveq.l	#-2,d1
	lsl.l	d0,d1
	not.l	d1
	subq.l	#1,d1			;..as bits 1 to #
	cmp.l	d1,d4
	beq	rxe_meta
rxe_nocomm:
	moveq.l	#0,d5			;comment malformed: none
rxe_meta:
	bset	#7,d5
	move.b	d5,XMSDE_Meta(a3)
rxe_done:
	moveq.l	#1,d0
rxe_end:
	move.l	8(a5),a0		;&DiskKey
	move.l	d2,(a0)+
	move.w	d3,(a0)			;new position
	movem.l	(sp)+,d2-d7/a2-a3
	unlk	a5
	rts

rxe_error:
	moveq.l	#0,d0
	bra	rxe_end

;- - end of dir: first unused entry - - - - - - - - - - - -

rxe_unused:
	move.l	d2,XMSDE_Key(a3)
	move.w	d3,XMSDE_Offset(a3)
	bsr	rxe_clear
	bsr	NextMSDE
	moveq.l	#1,d0
	bra	rxe_end

rxe_clear:
	move.l	a3,a1
	moveq.l	#MSDE_Sizeof/4-1,d0
	moveq.l	#0,d1
rxe_clp:
	move.l	d1,(a1)+
	dbf	d0,rxe_clp
	clr.l	XMSDE_MMilSecs(a3)
	clr.l	XMSDE_Owner(a3)
	rts

;- - volume label - - - - - - - - - - - - - - - - - - - - -

rxe_label:
	move.l	d2,XMSDE_Key(a3)
	move.w	d3,XMSDE_Offset(a3)
	bsr	rxe_clear
	move.l	#"    ",d0
	move.l	d0,MSDE_Name(a3)
	move.l	d0,MSDE_Name+4(a3)
	move.w	d0,MSDE_Name+8(a3)
	move.b	d0,MSDE_Name+10(a3)
	move.b	#$08,MSDE_Flags(a3)
	moveq.l	#0,d4
	move.b	1(a2),d4		;character count
	cmp.b	#11,d4
	bls	rxe_l1
	moveq.l	#11,d4
rxe_l1:
	move.l	InvCodePage(a4),a6
	lea	2(a2),a0
	lea	MSDE_Name(a3),a1
	subq.w	#1,d4
	bmi	rxe_l3
rxe_l2:
	moveq.l	#0,d1
	moveq.l	#0,d0
	move.b	(a0)+,d1
	move.b	(a0)+,d0
	bsr	ExUnitToChar
	move.b	d0,(a1)+
	dbf	d4,rxe_l2
	cmp.b	#$e5,MSDE_Name(a3)
	bne	rxe_l3
	move.b	#$05,MSDE_Name(a3)	;$e5 marks deleted entries
rxe_l3:
	bsr	NextMSDE
	moveq.l	#1,d0
	bra	rxe_end

;--- UTF-16 code unit -> character -------------------------
; d1.b <- low byte, d0.b <- high byte (rest of both cleared),
; a6 <- InvCodePage or 0;
; d0.b -> character, '_' if not available

ExUnitToChar:
	cmp.w	#0,a6
	beq	eux_plain
	move.b	(a6,d0.l),d0		;page of high byte
	beq	eux_dummy
	lsl.w	#8,d0
	move.b	d1,d0
	move.b	(a6,d0.l),d0
	bne	eux_end
eux_dummy:
	moveq.l	#'_',d0
eux_end:
	rts
eux_plain:
	tst.b	d0
	bne	eux_dummy		;above U+00FF
	move.b	d1,d0
	bne	eux_end
	bra	eux_dummy

;--- go to next dir entry ----------------------------------
; !ATTENTION!
; d2 <-> ULONG Block #
; d3 <-> UWORD Offset

NextMSDE:
	add.w	#MSDE_Sizeof,d3
	cmp.w	BlockSize(a4),d3
	bcs.s	nms_end			;same Block

	moveq.l	#0,d3			;go to beginning..
	move.l	d2,d0
	bsr	NextBlock		;..of next Block
	move.l	d0,d2
nms_end:
	rts

;--- enarge dir --------------------------------------------
; <- struct XLock *dir;
; -> ULONG new Block # or 0;

EXD_NEWCLU	= -4
EXD_CLUSTER	= -8
EXD_NEWBLOCK	= -12
EXD_BLOCK	= -16
EXD_BCOUNT	= -17

ExtendDir:
	cmp.w	#-2,FATType(a4)
	beq	ExtendDirEx
	link.w	a5,#-20
	move.l	a2,-(sp)
	move.l	8(a5),a0		;&XLock
	move.l	RootCluster(a4),d0
	tst.l	XL_Parent(a0)
	beq.s	xtd_2			;special case: FAT32 root dir

	bsr	FirstCluster
xtd_2:
	move.l	d0,EXD_CLUSTER(a5)	;Start cluster #
	bsr	ExtendChain
	move.l	d0,EXD_NEWCLU(a5)	;new Cluster #
	bmi.s	xtd_error		;no free Clusters

	bsr	Cluster2Block		;of new Cluster..
	move.l	d0,EXD_NEWBLOCK(a5)	;first new Block #
	move.l	d0,EXD_BLOCK(a5)
	move.b	BlocksPerCluster(a4),EXD_BCOUNT(a5) ;..all blocks..
xtd_loop:
	move.l	EXD_BLOCK(a5),d0
	moveq.l	#RB_DIRNEW,d1
	bsr	ReadBlocks
	tst.l	d0
	beq.s	xtd_nomem

	move.l	d0,a2			;&Block contents
	bsr	BlockChanged
	move.l	a2,a0
	move.w	BlockSize(a4),d1
	ZCLRL_INIT d2			;68000 only: zero reg for CLRQ
xtd_clear:
	CLRQ	(a0)+,d2		;..zero filled
	subq.w	#8,d1
	bgt.s	xtd_clear

	tst.l	EXD_CLUSTER(a5)
	beq.s	xtd_init		;1. Block of new dir
xtd_write:
	addq.l	#1,EXD_BLOCK(a5)
	subq.b	#1,EXD_BCOUNT(a5)
	bgt.s	xtd_loop

	move.l	EXD_NEWBLOCK(a5),d0	;success!!
xtd_end:
	move.l	(sp)+,a2
	unlk	a5
	rts

xtd_nomem:
	cmp.w	#225,ErrorNum(a4)
	beq.s	xtd_error		;a read error stays one
	move.w	#103,ErrorNum(a4)
xtd_error:
	moveq.l	#0,d0
	bra.s	xtd_end

xtd_init:
	move.l	8(a5),a0		;&XLock
	tst.w	FATType(a4)
	bpl.s	xtd_i1

	move.w	EXD_NEWCLU(a5),XL_MSDE+MSDE_1H(a0)
xtd_i1:
	move.w	EXD_NEWCLU+2(a5),XL_MSDE+MSDE_1L(a0) ;new Cluster = Start
	move.l	a2,a1
	bsr	MakeIntRef		;copy of dir descriptor..
	move.b	#'.',(a2)		;..as self link
	move.l	8(a5),a0
	move.l	XL_Parent(a0),d0
	beq.s	xtd_i2			;no higher than root

	move.l	d0,a0			;of &XLock of parent dir..
xtd_i2:
	move.l	a0,-(sp)		;MakeIntRef clobbers a0, and d0 via R2CopyMSDE
	lea	MSDE_Sizeof(a2),a1
	bsr	MakeIntRef		;..copy dir descriptor..
	move.w	#"..",MSDE_Sizeof(a2)	;..as parent link
	move.l	(sp)+,a0
	tst.l	XL_Parent(a0)
	bne.s	xtd_idone
;	Microsoft FAT spec: when the parent is the root, ".." must hold
;	cluster 0, not the actual root cluster. Linux and Windows
;	tolerate either form, but fsck.vfat flags the non-zero variant
;	on FAT32 volumes.
	clr.w	MSDE_Sizeof+MSDE_1L(a2)
	clr.w	MSDE_Sizeof+MSDE_1H(a2)
xtd_idone:
	moveq.l	#-1,d0
	move.l	d0,EXD_CLUSTER(a5)	;"initialized"
	bra.s	xtd_write

;--- ExtendDir() private: make internal reference ----------
; a0 <- struct XLock *source;
; a1 <- struct MSDirEntry *target;

MakeIntRef:
	add.w	#XL_MSDE+MSDE_unused1,a0
	move.l	#"    ",d0
	move.l	d0,(a1)+
	move.l	d0,(a1)+
	move.l	d0,(a1)+
	move.b	#$10,-1(a1)		;MSDE_Flags = "dir"
	bra.w	R2CopyMSDE		;copy rest and reverse #s

;--- check free dir space ----------------------------------
; <- struct XLock *dir, struct DiskKey *StartPosition,
;    struct ExtMSDirEntry *needed;
; return value in StartPosition

CheckDirSpace:
	move.l	d2,-(sp)
	move.l	16(sp),a0		;&ExtMSDirEntry
	moveq.l	#1,d2
	tst.l	XMSDE_ExtKey(a0)
	beq.s	cds_demand		;standard entry only

	add.b	XMSDE_ExtNum(a0),d2	;+ ext entries
cds_demand:
	lsl.l	#5,d2			;demand in bytes
	tst.w	FATType(a4)
	bmi.s	cds_subdir		;FAT32: all dirs are extendable

	move.l	8(sp),a0		;&XLock of dir
	tst.l	XL_Parent(a0)
	bne.s	cds_subdir

	move.l	12(sp),a0
	move.l	(a0),d0			;# Start block
	beq.s	cds_rootfull

	move.l	RootDirEnd(a4),d1
	sub.l	d0,d1
	mulu.w	BlockSize(a4),d1
	moveq.l	#0,d0
	move.w	4(a0),d0		;Offset
	sub.l	d0,d1			;free space in root..
	cmp.l	d2,d1
	bcc.s	cds_end			;..suffices
cds_rootfull:
	move.w	#232,ErrorNum(a4)	;fixed length root full
	move.w	#232,LastDosError(a4)	;s_return takes 232 for the end of a directory
	clr.l	(a0)
	bra.s	cds_end

cds_subdir:
	move.l	12(sp),a0
	move.l	(a0),d0			;# Start block
	beq.s	cds_extend		;subdir full

	moveq.l	#0,d1
	move.w	4(a0),d1
	add.l	d1,d2			;honor Offset
cds_sloop:
	moveq.l	#0,d1
	move.w	BlockSize(a4),d1
	sub.l	d1,d2
	bls.s	cds_end			;as needed..

	bsr	NextBlock		;..get follow up blocks
	tst.l	d0
	bne.s	cds_sloop
cds_extend:
	move.l	8(sp),a0
	move.l	a0,-(sp)
	bsr	ExtendDir		;enlarge sub dir
	addq.l	#4,sp
	move.l	12(sp),a0
	tst.l	d0
	beq.s	cds_subfull		;no space

	tst.l	(a0)
	bne.s	cds_end

	move.l	d0,(a0)+
	clr.w	(a0)
	bra.s	cds_end
cds_subfull:
	clr.l	(a0)
	cmp.w	#225,ErrorNum(a4)
	beq.s	cds_end			;a read error stays one
	move.w	#221,ErrorNum(a4)	;"Disk full"
cds_end:
	move.l	(sp)+,d2
	rts

;--- examine next Object -----------------------------------
; <- struct XLock *dir, struct FileInfoBlock *fib;
; -> BOOL ok;

EXN_DISKKEY	= -8
EXN_MSDEBUF	= -8-XMSDE_Sizeof

ExamineNext:
	link.w	a5,#EXN_MSDEBUF
	movem.l	a2/a3,-(sp)
	lea	EXN_MSDEBUF(a5),a3	;&ExtMSDirEntry
	move.l	12(a5),a2		;&FileInfoBlock
	tst.l	8(a5)
	bne.s	exn_1

	move.l	RootXLock(a4),8(a5)
exn_1:
	move.l	FIB_DiskKey(a2),EXN_DISKKEY(a5)
	move.w	FIB_Position(a2),EXN_DISKKEY+4(a5)
	bclr	#0,EXN_DISKKEY+5(a5)	;not the start?
	bne.s	exn_read		;get next entry

	move.l	8(a5),a0
	moveq.l	#$18,d0
	and.b	XL_MSDE+MSDE_Flags(a0),d0
	beq.s	exn_nodir		;not a dir

	bsr	DirBlock
	move.l	d0,EXN_DISKKEY(a5)	;Disk Block # of dir
	clr.w	EXN_DISKKEY+4(a5)	;begin at 1. entry
exn_read:
	move.l	a3,-(sp)
	pea	EXN_DISKKEY(a5)
	bsr	ReadXMSDE
	addq.w	#8,sp
	tst.w	ErrorNum(a4)
	bne.s	exn_error		;read error

	tst.w	d0
	beq.s	exn_dirend		;end of chain

	move.b	MSDE_Name(a3),d0
	beq.s	exn_dirend		;unused from here

	cmp.b	#MSDEB_DELETED,d0
	beq.s	exn_read		;skip deleted,..

	cmp.b	#'.',d0
	beq.s	exn_read		;..internal and..

	btst	#3,MSDE_Flags(a3)
	bne.s	exn_read		;..Disk name entries

	move.l	a2,-(sp)
	move.l	a3,-(sp)
	bsr	GiveFileInfo
	addq.w	#8,sp
	moveq.l	#TRUE,d0		;"ok"
exn_end:
	move.l	EXN_DISKKEY(a5),FIB_DiskKey(a2)
	moveq.l	#1,d1			;started
	or.w	EXN_DISKKEY+4(a5),d1
	move.w	d1,FIB_Position(a2)
exn_done:
	movem.l	(sp)+,a2/a3
	unlk	a5
	rts

exn_nodir:
	move.w	#212,ErrorNum(a4)
	moveq.l	#FALSE,d0
	bra.s	exn_done
exn_dirend:
	move.w	#232,ErrorNum(a4)
exn_error:
	clr.l	EXN_DISKKEY(a5)
	moveq.l	#FALSE,d0
	bra.s	exn_end

;--- examine Object ----------------------------------------
; <- struct XLock *Object, struct FileInfoBlock *fib;
; -> BOOL ok;

ExamineKey:
	move.l	4(sp),d0
	bne.s	ekey_1

	move.l	RootXLock(a4),d0
ekey_1:
	move.l	d0,a0			;&XLock
	tst.w	XL_Flags(a0)
	bpl.s	ekey_2

	move.l	a0,-(sp)
	bsr	UpdateDir
	move.l	(sp)+,a0
ekey_2:
	move.l	8(sp),a1		;&FileInfoBlock
	move.l	XL_Key(a0),FIB_DiskKey(a1)
	move.l	a1,-(sp)
	pea	XL_MSDE(a0)
	bsr	GiveFileInfo
	addq.w	#4,sp
	move.l	(sp)+,a1
	clr.w	FIB_Position(a1)	;ExamineNext() starts, set after the name
	moveq.l	#TRUE,d0
	rts

;--- fill in File Info Block -------------------------------
; <- struct ExtMSDirEntry *xmsde, struct FileInfoBlock *target

GiveFileInfo:
	movem.l	a2-a3,-(sp)
	movem.l	12(sp),a2-a3		;&ExtMSDirEntry, &FileInfoBlock

;- - name  - - - - - - - - - - - - - - - - - - - - - - - - -

	move.l	a2,a0
	lea	FIB_Name(a3),a1
	bsr	GetBName

;- - type  - - - - - - - - - - - - - - - - - - - - - - - - -

	move.b	MSDE_Flags(a2),d0
	moveq.l	#1,d1
	btst	#3,d0
	bne.s	gfi_1			;root dir = 1

	moveq.l	#2,d1
	btst	#4,d0
	bne.s	gfi_1			;sub dir = 2

	moveq.l	#-3,d1			;file = -3
gfi_1:
	move.l	d1,FIB_DirEntryType(a3)
	move.l	d1,FIB_EntryType(a3)	;for buggy applications

;- - protection bits - - - - - - - - - - - - - - - - - - - -

	FAT_TO_DOS_PROTECTION
	move.l	d1,FIB_Protection(a3)
	clr.l	FIB_OwnerUID(a3)	;not that of the last object

;- - date, time  - - - - - - - - - - - - - - - - - - - - - -

	move.l	MSDE_Time(a2),d0
	lea	FIB_Date(a3),a1
	bsr	Date2Dos		;last changed

	btst	#0,CmdFlags(a4)
	beq.s	gfi_nocomment

	pea	FIB_Comment(a3)
	move.l	a2,-(sp)		;extra timestamps..
	bsr	TimeMSDE2BStr		;..as comment..
	addq.l	#8,sp
	bra.s	gfi_sizes
gfi_nocomment:
	clr.w	FIB_Comment(a3)		;..or not

;- - size  - - - - - - - - - - - - - - - - - - - - - - - - -

gfi_sizes:
	move.l	MSDE_FSize(a2),d0
	cmp.w	#-2,FATType(a4)
	bne	gfi_size
	btst	#3,MSDE_Flags(a2)
	bne	gfi_xroot		;the root has no set
	moveq.l	#0,d1
	move.b	XMSDE_MMilSecs(a2),d1
	cmp.b	#199,d1
	bhi	gfi_xmeta		;not valid
	lsr.w	#1,d1			;10 ms units -> ticks
	add.l	d1,FIB_Date+DS_Ticks(a3)
gfi_xmeta:
	tst.b	XMSDE_Meta(a2)
	bpl	gfi_xroot
	bsr	ExGiveMeta		;what the own entries hold
gfi_xroot:
	btst	#4,MSDE_Flags(a2)
	beq	gfi_file
	moveq.l	#0,d0			;a directory has no size
	clr.l	ExamSizeHi(a4)
	clr.l	ExamSizeLo(a4)
	bra	gfi_size
gfi_file:
	move.l	XMSDE_SizeHi(a2),ExamSizeHi(a4)
	move.l	d0,ExamSizeLo(a4)
	tst.l	XMSDE_SizeHi(a2)
	beq	gfi_size
	moveq.l	#-1,d0			;4 Gbyte or more shows as 4 Gbyte -1
gfi_size:
	move.l	d0,FIB_Size(a3)		;length in Bytes

	cmp.w	#-2,FATType(a4)
	bne	gfi_lo
	move.l	XMSDE_SizeHi(a2),d1
	beq	gfi_lo
	move.l	d2,-(sp)
	move.l	d1,d2
	move.l	MSDE_FSize(a2),d0
	add.l	BlockMask(a4),d0
	moveq.l	#0,d1
	addx.l	d1,d2			;carry into the high half
	move.w	BlockShift(a4),d1
	lsr.l	d1,d0
	neg.w	d1
	add.w	#32,d1
	lsl.l	d1,d2
	or.l	d2,d0			;# blocks of the full size..
	move.l	(sp)+,d2
	bra	gfi_round
gfi_lo:
	move.l	FIB_Size(a3),d0
	add.l	BlockMask(a4),d0
	move.w	BlockShift(a4),d1
	lsr.l	d1,d0			;# blocks..
gfi_round:
	moveq.l	#0,d1
	move.l	ClusterBlocks(a4),d1			;..rounded up to whole Clusters..
	subq.l	#1,d1
	add.l	d1,d0
	not.l	d1
	and.l	d1,d0
	move.l	d0,FIB_NumBlocks(a3)	;..= used blocks

gfi_end:
	movem.l	(sp)+,a2-a3
	rts

;--- exFAT: what fat95's own entries hold into a File Info Block
; a2 <- &ExtMSDirEntry, a3 <- &FileInfoBlock; keeps d0

ExGiveMeta:
	move.l	d0,-(sp)
	move.l	a2,a0
	bsr	ExCurProt
	move.l	d1,FIB_Protection(a3)
	moveq.l	#$7f,d0
	and.b	XMSDE_Meta(a2),d0
	beq	egm_owner		;no comment of its own
	lea	FIB_Comment(a3),a1
	move.b	d0,(a1)+
	clr.b	(a1,d0.w)
	move.l	a2,a0
	bsr	ExReadComment
egm_owner:
	move.l	XMSDE_Owner(a2),FIB_OwnerUID(a3)
	move.l	(sp)+,d0
	rts

;--- examine whole dir -------------------------------------
; <- struct XLock *dir, struct ExAllData *target buffer, ULONG buffer size,
;    ULONG type, struct ExAllControl *parameters;
; -> BOOL continue;

EXA_STRUCTSIZE	= -2
EXA_DISKKEY	= -8
EXA_LASTKEY	= -16
EXA_LASTENTRY	= -20
EXA_MSDEBUF	= -20-XMSDE_Sizeof

ExamineAll:
	link.w	a5,#EXA_MSDEBUF
	movem.l	d2-d4/a2-a3,-(sp)

;- - preparation - - - - - - - - - - - - - - - - - - - - - -

	moveq.l	#0,d3			;# entries
	move.l	20(a5),d4		;type
	subq.l	#1,d4
	moveq.l	#7,d1
	cmp.l	d1,d4
	bcc.w	exa_badtype

	lea	exa_sizes(pc),a0
	add.w	d4,a0
	moveq.l	#0,d0
	move.b	(a0),d0
	move.w	d0,EXA_STRUCTSIZE(a5)	;size per ExAllData
	move.l	8(a5),a0		;&XLock
	moveq.l	#$18,d0
	and.b	XL_MSDE+MSDE_Flags(a0),d0
	beq.w	exa_nodir		;not a dir

	move.l	24(a5),a1		;&ExAllControl
	move.l	EAC_LastKey(a1),d0
	beq.s	exa_new			;restart..

	move.l	d0,d1
	lsl.l	#5,d1			;*= MSDE_Sizeof
	and.l	BlockMask(a4),d1
	move.w	BlockShift(a4),d2
	subq.w	#5,d2
	lsr.l	d2,d0			;..or resume previous invocation
	clr.l	EAC_LastKey(a1)
	move.l	TotalBlocks(a4),d3
	lsl.l	d2,d3
	lsr.l	d2,d3
	cmp.l	TotalBlocks(a4),d3
	bne	exa_far			;128 GBytes or more
	moveq.l	#0,d3
	bra.s	exa_start
exa_new:
	bsr	DirBlock
	moveq.l	#0,d1			;begin at 1. entry
exa_start:
	move.l	d0,EXA_DISKKEY(a5)
	move.w	d1,EXA_DISKKEY+4(a5)
	move.l	12(a5),a2		;&target
	move.l	16(a5),d2		;space remaining
	clr.l	EXA_LASTENTRY(a5)

;- - read entry  - - - - - - - - - - - - - - - - - - - - - -

exa_entry:
	move.l	EXA_DISKKEY(a5),EXA_LASTKEY(a5)
	move.w	EXA_DISKKEY+4(a5),EXA_LASTKEY+4(a5)
	pea	EXA_MSDEBUF(a5)
	pea	EXA_DISKKEY(a5)
	bsr	ReadXMSDE
	addq.w	#8,sp
	move.w	ErrorNum(a4),d1
	bne.w	exa_done		;read error

	tst.w	d0
	beq.w	exa_dirend		;end of chain

	lea	EXA_MSDEBUF(a5),a0
	move.b	(a0),d0
	beq.w	exa_dirend		;all done!!

	cmp.b	#MSDEB_DELETED,d0
	beq.s	exa_entry		;skip deleted,..

	cmp.b	#'.',d0
	beq.s	exa_entry		;..internal and..

	btst	#3,MSDE_Flags(a0)
	bne.s	exa_entry		;..Disk name entries

	moveq.l	#0,d0
	move.w	EXA_STRUCTSIZE(a5),d0
	sub.l	d0,d2
	bcs.w	exa_overrun		;no space for ExAllData

	ZCLRL_INIT d1
	ZCLRL	(a2),d1			;ED_Next
	move.l	a2,a3
	add.w	d0,a3			;&target for Strings

;- - Name - - - - - - - - - - - - - - - - - - - - - - - - -

	moveq.l	#0,d0
	move.b	XMSDE_FNLength(a0),d0
	bne.s	exa_2

	moveq.l	#21,d0			;max short name size, %% included
exa_2:
	addq.l	#2+3,d0
	and.w	#-4,d0			;longword aligned
	sub.l	d0,d2
	bcs.w	exa_overrun		;no room for Name

	move.l	a3,d1
	addq.l	#1,d1
	move.l	d1,ED_Name(a2)
	move.l	a3,a1
	add.l	d0,a3
	bsr	GetBName
	tst.w	d4
	beq.w	exa_match

;- - Type  - - - - - - - - - - - - - - - - - - - - - - - - -

	move.b	EXA_MSDEBUF+MSDE_Flags(a5),d0
	moveq.l	#2,d1
	btst	#4,d0
	bne.s	exa_3			;sub dir = 2

	moveq.l	#-3,d1			;file = -3
exa_3:
	move.l	d1,ED_Type(a2)
	cmp.w	#2,d4
	ifd	__68020__
	bcs	exa_match
	else
	bcs.w	exa_match		;68000 zero-register setup extends the span
	endif

;- - file length - - - - - - - - - - - - - - - - - - - - - -

	move.l	EXA_MSDEBUF+MSDE_FSize(a5),ED_Size(a2)
	cmp.w	#-2,FATType(a4)
	bne	exa_size
	btst	#4,EXA_MSDEBUF+MSDE_Flags(a5)
	beq	exa_file
	moveq.l	#0,d1			;a directory has no size
	bra	exa_dsize
exa_file:
	tst.l	EXA_MSDEBUF+XMSDE_SizeHi(a5)
	beq	exa_xsize
	moveq.l	#-1,d1			;4 Gbyte or more shows as 4 Gbyte -1
exa_dsize:
	move.l	d1,ED_Size(a2)		;d0 keeps MSDE_Flags for the protection
exa_xsize:
	cmp.w	#3,d4
	bcs	exa_match
	FAT_TO_DOS_PROTECTION
	tst.b	EXA_MSDEBUF+XMSDE_Meta(a5)
	bpl	exa_xprot		;a standard set: as on FAT
	lea	EXA_MSDEBUF(a5),a0
	bsr	ExCurProt
exa_xprot:
	move.l	d1,ED_Prot(a2)
	cmp.w	#4,d4
	bcs	exa_match
	move.l	EXA_MSDEBUF+MSDE_Time(a5),d0
	lea	ED_Days(a2),a1
	bsr	Date2Dos		;"last changed"..
	moveq.l	#0,d0
	move.b	EXA_MSDEBUF+XMSDE_MMilSecs(a5),d0
	cmp.b	#199,d0
	bhi	exa_xcomm		;not valid
	lsr.w	#1,d0
	add.l	d0,ED_Ticks(a2)		;..to the tick
exa_xcomm:
	cmp.w	#5,d4
	bcs	exa_match
	moveq.l	#$7f,d0
	and.b	EXA_MSDEBUF+XMSDE_Meta(a5),d0
	beq	exa_xstamp		;no comment of its own
	moveq.l	#2+3,d1
	add.l	d0,d1
	and.w	#-4,d1			;BStr, NUL, longword aligned
	sub.l	d1,d2
	bcs	exa_overrun
	move.l	a3,a1
	add.l	d1,a3
	move.b	d0,(a1)+
	move.l	a1,ED_Comment(a2)
	clr.b	(a1,d0.w)
	lea	EXA_MSDEBUF(a5),a0
	bsr	ExReadComment
	bra	exa_xowner
exa_xstamp:
	tst.b	EXA_MSDEBUF+XMSDE_Meta(a5)
	bpl	exa_comm		;no own entry: as on FAT
	btst	#0,CmdFlags(a4)
	beq	exa_xnone
	moveq.l	#60,d0
	sub.l	d0,d2
	bcs	exa_overrun
	move.l	a3,d1
	addq.l	#1,d1
	move.l	d1,ED_Comment(a2)
	move.l	a3,-(sp)
	add.l	d0,a3
	pea	EXA_MSDEBUF(a5)
	bsr	TimeMSDE2BStr		;extra time stamps
	addq.l	#8,sp
	bra	exa_xowner
exa_xnone:
	clr.l	ED_Comment(a2)
exa_xowner:
	cmp.w	#6,d4
	bcs	exa_match
	move.l	EXA_MSDEBUF+XMSDE_Owner(a5),ED_OwnerUID(a2)
	bra	exa_match		;own entries present here
exa_size:
	cmp.w	#3,d4
	bcs.s	exa_match

;- - protection bits - - - - - - - - - - - - - - - - - - - -

	FAT_TO_DOS_PROTECTION
	move.l	d1,ED_Prot(a2)
	cmp.w	#4,d4
	bcs.s	exa_match

;- - date and time - - - - - - - - - - - - - - - - - - - - -

	move.l	EXA_MSDEBUF+MSDE_Time(a5),d0
	lea	ED_Days(a2),a1
	bsr	Date2Dos		;"last changed"
	cmp.w	#5,d4
	bcs.s	exa_match

;- - extra time stamps as comment  - - - - - - - - - - - - -

exa_comm:
	btst	#0,CmdFlags(a4)
	beq.s	exa_nocomment

	moveq.l	#60,d0
	sub.l	d0,d2
	bcs.w	exa_overrun		;no room

	move.l	a3,d1
	addq.l	#1,d1
	move.l	d1,ED_Comment(a2)
	move.l	a3,-(sp)
	add.l	d0,a3
	pea	EXA_MSDEBUF(a5)
	bsr	TimeMSDE2BStr
	addq.l	#8,sp
	bra.s	exa_8
exa_nocomment:
	ZCLRL_INIT d0
	ZCLRL	ED_Comment(a2),d0
exa_8:
	cmp.w	#6,d4
	bcs.s	exa_match

;- - owner Info  - - - - - - - - - - - - - - - - - - - - - -

	ZCLRL_INIT d0
	ZCLRL	ED_OwnerUID(a2),d0

;- - entry complete  - - - - - - - - - - - - - - - - - - - -

exa_match:
	move.l	24(a5),a1		;&ExAllControl
	move.l	EAC_MatchString(a1),d1
	beq.s	exa_hook		;no slection pattern

	move.l	d2,-(sp)
	move.l	ED_Name(a2),d2
	CALLDOS	MatchPatternNoCase
	move.l	(sp)+,d2
	tst.l	d0
	beq.w	exa_entry		;Name mismatch, skip

	move.l	24(a5),a1		;&ExAllControl
exa_hook:
	move.l	EAC_MatchFunc(a1),d1
	beq.s	exa_next		;no hook

	move.l	d1,a0			;&Hook
	move.l	H_Entry(a0),d1
	beq.s	exa_next		;hook invalid

	move.l	a2,-(sp)
	move.l	a2,a1			;&ExAllData
	lea	20(a5),a2		;&Type
	move.l	d1,a6
	jsr	(a6)			;hook has..
	move.l	(sp)+,a2
	tst.l	d0
	beq.w	exa_entry		;..disqualified this entry
exa_next:
	addq.l	#1,d3			;1 more
	move.l	EXA_LASTENTRY(a5),d0	;append to..
	beq.s	exa_n1

	move.l	d0,a0
	move.l	a2,(a0)			;..previous item
exa_n1:
	move.l	a2,EXA_LASTENTRY(a5)
	move.l	a3,a2
	bra.w	exa_entry

;- - 128 GBytes or more: EAC_LastKey lacks the high bits of
;    the block, so it counts the blocks of the directory

exa_far:
	move.l	d1,-(sp)
	move.l	d0,d3			;blocks to skip
	move.l	8(a5),a0		;&XLock
	bsr	DirBlock
	bra.s	exa_fnext
exa_fclust:
	cmp.l	ClusterBlocks(a4),d3
	bcs.s	exa_finside
	sub.l	ClusterBlocks(a4),d3
	bsr.s	exa_ncluster
exa_fnext:
	tst.l	d0
	bne.s	exa_fclust
	bra.s	exa_ffound		;end of the dir
exa_finside:
	add.l	d3,d0
exa_ffound:
	move.l	(sp)+,d1
	moveq.l	#0,d3
	bra	exa_start

exa_ncluster:
	add.l	ClusterBlocks(a4),d0
	subq.l	#1,d0
	bra	NextBlock		;first block of the next cluster

;- - Return - - - - - - - - - - - - - - - - - - - - - - - -

exa_overrun:				;if buffer full..
	move.l	24(a5),a1		;&ExAllControl
	move.l	d3,(a1)			;EAC_Entries
	move.l	EXA_LASTKEY(a5),d0
	move.w	BlockShift(a4),d2
	subq.w	#5,d2
	move.l	TotalBlocks(a4),d1
	lsl.l	d2,d1
	lsr.l	d2,d1
	cmp.l	TotalBlocks(a4),d1
	beq.s	exa_key

	move.l	d0,d4
	sub.l	a2,a2			;blocks before the cluster
	move.l	8(a5),a0		;&XLock
	bsr	DirBlock
	bra.s	exa_onext
exa_oclust:
	move.l	d4,d1
	sub.l	d0,d1
	cmp.l	ClusterBlocks(a4),d1
	bcs.s	exa_oinside
	add.l	ClusterBlocks(a4),a2
	bsr.s	exa_ncluster
exa_onext:
	tst.l	d0
	bne.s	exa_oclust
	bra.s	exa_nokey		;FAT not readable
exa_oinside:
	move.l	a2,d0
	add.l	d1,d0
exa_key:
	lsl.l	d2,d0
	move.w	EXA_LASTKEY+4(a5),d1
	lsr.w	#5,d1			;/= MSDE_Sizeof
	or.w	d1,d0
	move.l	24(a5),a1		;&ExAllControl
	move.l	d0,EAC_LastKey(a1)	;..do go on here..
	moveq.l	#TRUE,d0		;..later
	bra.s	exa_end

exa_badtype:
	moveq.l	#115,d1			;invalider ExAllData Type
	bra.s	exa_done
exa_nodir:
	move.w	#212,d1			;"not a dir"
	bra.s	exa_done
exa_nokey:
	move.w	ErrorNum(a4),d1
	bne.s	exa_done
exa_dirend:
	move.w	#232,d1			;"all done"
exa_done:
	move.w	d1,ErrorNum(a4)
	move.l	24(a5),a1		;&ExAllControl
	move.l	d3,(a1)			;EAC_Entries
	moveq.l	#FALSE,d0
exa_end:
	movem.l	(sp)+,d2-d4/a2-a3
	unlk	a5
	rts

exa_sizes:
	dc.b	ED_Type, ED_Size, ED_Prot, ED_Days
	dc.b	ED_Comment, ED_OwnerUID, ED_Sizeof
	even

;--- set protection bits -----------------------------------
; <- struct XLock *base dir, BPTR_BSTR Name, ULONG bits;
; -> BOOL ok;

SetProtect:
	link.w	a5,#0
	move.l	a3,-(sp)
	pea	INTERNAL_MODE&EXCLUSIVE_LOCK
	move.l	12(a5),-(sp)
	move.l	8(a5),-(sp)
	bsr	LocateObj
	add.w	#12,sp
	tst.l	d0
	beq.s	spr_error		;Object not found

	move.l	d0,a3			;&XLock
	moveq.l	#$ffffffd8,d1
	and.b	XL_MSDE+MSDE_Flags(a3),d1
	move.l	16(a5),d0
	btst	#7,d0			;(undocumented)..
	beq.s	spr_1

	bset	#1,d1			;..= "hidden"
spr_1:
	btst	#5,d0			;"pure"..
	beq.s	spr_2

	bset	#2,d1			;..= "System"
spr_2:
	btst	#4,d0			;"archived"..
	bne.s	spr_3

	bset	#5,d1			;..= "not changed"
spr_3:
	and.w	#5,d0			;"no writing" or "no deleting"..
	beq.s	spr_4

	bset	#0,d1			;..= "read only"
spr_4:
	move.b	d1,XL_MSDE+MSDE_Flags(a3)
	cmp.w	#-2,FATType(a4)
	beq	spr_exfat
	lea	XL_MSDE(a3),a0
	bsr	WriteMSDE
	move.l	a3,a1
	bsr	CloseXLock
	moveq.l	#TRUE,d0		;"OK"
spr_end:
	move.l	(sp)+,a3
	unlk	a5
	rts

spr_error:
	moveq.l	#FALSE,d0
	bra.s	spr_end

spr_exfat:
	move.l	16(a5),XL_MSDE+XMSDE_Prot(a3) ;all bits, in own entries if need be
	tst.b	XL_MSDE+XMSDE_Meta(a3)
	bmi	spr_meta
	clr.l	XL_MSDE+XMSDE_Owner(a3)	;valid with own entries only
spr_meta:
	move.l	a3,a0
	sub.l	a1,a1			;comment stays
	bsr	ExSetMeta
	move.l	d0,-(sp)
	move.l	a3,a1
	bsr	CloseXLock
	move.l	(sp)+,d0
	bra.s	spr_end

;--- set owner, exFAT --------------------------------------
; <- struct XLock *base dir, BPTR_BSTR Name, ULONG UID << 16 + GID;
; -> BOOL ok;

SetOwner:
	link.w	a5,#0
	move.l	a3,-(sp)
	pea	INTERNAL_MODE&EXCLUSIVE_LOCK
	move.l	12(a5),-(sp)
	move.l	8(a5),-(sp)
	bsr	LocateObj
	add.w	#12,sp
	tst.l	d0
	beq.s	spr_error		;Object not found
	move.l	d0,a3
	lea	XL_MSDE(a3),a0
	bsr	ExCurProt
	move.l	d1,XL_MSDE+XMSDE_Prot(a3)
	move.l	16(a5),XL_MSDE+XMSDE_Owner(a3)
	bra.s	spr_meta

;--- set datestamps ----------------------------------------
; <- struct XLock *xl, LONG mode;
; mode: 0 = read, 1 = write, 2 = Init of a new entry, 3 = Init keeping the
; long name or exFAT set on disk
; -> BOOL ok, for modes 0 and 1

TouchXLock:
	link.w	a5,#-DS_Sizeof
	move.l	d2,-(sp)
	pea	-DS_Sizeof(a5)
	bsr	_DateStamp
	pea	-DS_Sizeof(a5)
	bsr	Date2MS
	addq.l	#8,sp
	swap	d0			;time << 16 + date
	move.l	8(a5),a0		;&XLock
	move.l	XL_Volume(a0),d1
	cmp.l	VolumeNode(a4),d1
	bne	txl_gone		;never write to another card
	add.w	#XL_MSDE,a0		;&ExtMSDirEntry
	tst.l	XL_Parent-XL_MSDE(a0)
	beq.s	txl_root		;special case root dir

	move.l	12(a5),d2		;mode
	subq.l	#1,d2
	bmi.s	txl_read
	beq.s	txl_write

	move.l	DS_Ticks-DS_Sizeof(a5),d1
	add.l	d1,d1
	divu.w	#200,d1
	swap	d1
	move.b	d1,MSDE_CMilSecs(a0)	;0.00 ~ 1.99 seconds
	move.l	d0,MSDE_CTime(a0)
txl_write:
	or.b	#$20,MSDE_Flags(a0)	;mark changed
	move.l	d0,MSDE_Time(a0)
txl_update:
	move.w	d0,MSDE_ADate(a0)
	cmp.w	#-2,FATType(a4)
	beq	txl_exfat
	subq.l	#1,d2
	beq.s	txl_all

	bsr	WriteMSDEFat		;write standard entry only
txl_end:
	move.l	(sp)+,d2
	unlk	a5
	rts

txl_read:
	cmp.w	MSDE_ADate(a0),d0
	beq.s	txl_ok			;already set

	btst	#1,CmdFlags(a4)
	beq.s	txl_ok			;user does not want that

	moveq.l	#ID_VALIDATED,d1
	cmp.l	DiskState(a4),d1
	beq.s	txl_update
txl_ok:
	moveq.l	#TRUE,d0
	bra.s	txl_end			;read only Disk, no error

txl_gone:
	move.w	#218,ErrorNum(a4)	;not mounted
	moveq.l	#FALSE,d0
	bra.s	txl_end

txl_all:
	clr.l	-(sp)
	move.l	a0,-(sp)
	bsr	WriteXMSDEFat		;with the long name
	addq.l	#8,sp
	bra.s	txl_end

txl_root:
	move.l	12(a5),d1		;mode
	subq.l	#1,d1
	bne.s	txl_ok

	move.l	d0,MSDE_Time(a0)	;set root date internally only
	bra.s	txl_ok

txl_exfat:
	tst.l	d2
	bmi	txl_exstd		;read: the change time stays
	move.l	DS_Ticks-DS_Sizeof(a5),d1
	add.l	d1,d1
	divu.w	#200,d1
	swap	d1
	move.b	d1,XMSDE_MMilSecs(a0)	;0.00 ~ 1.99 seconds
	subq.l	#1,d2
	bmi	txl_exstd		;write
	beq	txl_exall		;init
	sub.w	#XL_MSDE,a0		;init keeping the set: &XLock
	sub.l	a1,a1
	bsr	ExSetMeta		;name entries byte for byte
	bra	txl_end
txl_exall:
	clr.l	-(sp)
	move.l	a0,-(sp)
	bsr	WriteXMSDEx
	addq.l	#8,sp
	bra	txl_end
txl_exstd:
	bsr	ExWriteStd
	bra	txl_end

;--- write the entry of a file whose clusters are to be freed
; The entry on the disk must not point to them any more when others get
; them. The XLock stays as it is, a contiguous file still needs its size.
; a0 <- &XLock, d0/d1 <- new size low/high, not above the old one
; d0 -> BOOL ok, or nothing changed (ErrorNum set)

CutEntry:
	movem.l	d2-d7/a2,-(sp)
	move.l	a0,a2
	move.l	XL_MSDE+MSDE_FSize(a2),d2
	move.l	XL_MSDE+XMSDE_SizeHi(a2),d3
	move.l	XL_MSDE+XMSDE_VDL(a2),d4
	move.l	XL_MSDE+XMSDE_VDLHi(a2),d5
	move.w	XL_MSDE+MSDE_1H(a2),d6
	swap	d6
	move.w	XL_MSDE+MSDE_1L(a2),d6
	move.b	XL_MSDE+MSDE_unused1(a2),d7
	move.l	d0,XL_MSDE+MSDE_FSize(a2)
	cmp.w	#-2,FATType(a4)
	bne.s	cue_first
	move.l	d1,XL_MSDE+XMSDE_SizeHi(a2)
	cmp.l	d5,d1
	bhi.s	cue_first		;valid data stays
	bcs.s	cue_valid
	cmp.l	d4,d0
	bcc.s	cue_first
cue_valid:
	move.l	d0,XL_MSDE+XMSDE_VDL(a2)
	move.l	d1,XL_MSDE+XMSDE_VDLHi(a2)
cue_first:
	or.l	d1,d0
	bne.s	cue_write
	clr.w	XL_MSDE+MSDE_1L(a2)	;empty
	tst.w	FATType(a4)
	bpl.s	cue_write
	clr.w	XL_MSDE+MSDE_1H(a2)
	cmp.w	#-2,FATType(a4)
	bne.s	cue_write
	clr.b	XL_MSDE+MSDE_unused1(a2)
cue_write:
	pea	1.w
	move.l	a2,-(sp)
	bsr	TouchXLock
	addq.l	#8,sp
	move.l	d2,XL_MSDE+MSDE_FSize(a2)
	move.w	d6,XL_MSDE+MSDE_1L(a2)
	swap	d6
	move.w	d6,XL_MSDE+MSDE_1H(a2)
	move.b	d7,XL_MSDE+MSDE_unused1(a2)
	cmp.w	#-2,FATType(a4)
	bne.s	cue_end
	move.l	d3,XL_MSDE+XMSDE_SizeHi(a2)
	move.l	d4,XL_MSDE+XMSDE_VDL(a2)
	move.l	d5,XL_MSDE+XMSDE_VDLHi(a2)
cue_end:
	movem.l	(sp)+,d2-d7/a2
	rts

;*** File Allocation Table *********************************
;--- free FAT flags ----------------------------------------

FreeFATFlags:
	move.l	FATFlags(a4),d1
	beq.s	fff_end

	move.l	FATBNum(a4),d0
	addq.l	#7,d0
	lsr.l	#3,d0
	move.l	d1,a1
	CALLEXEC FreeMem
	clr.l	FATFlags(a4)
fff_end:
	rts

;--- new "FAT changed" flags -------------------------------

NewFATFlags:
	bsr	FreeFATFlags
	tst.w	FATType(a4)		;this much work..
	ble.s	nff_end			;..only for FAT16

	move.l	FATBNum(a4),d0
	addq.l	#7,d0
	lsr.l	#3,d0
	move.l	#MEMF_CLEAR,d1
	CALLEXEC AllocMem
	move.l	d0,FATFlags(a4)
nff_end:
	rts

;--- read --------------------------------------------------
; -> &FAT or 0;

ReadFAT:
	movem.l	d2-d4/a2,-(sp)
	bsr	InitDirtyState
	tst.l	d0
	bne.s	rf_ready
	movem.l	(sp)+,d2-d4/a2
	rts
rf_ready:
	tst.w	FATType(a4)		;buffer huge 32bit FATs..
	bmi.w	rf_32bit		;..windowed

	move.l	FATBuffer(a4),d0
	bne.s	rf_start

	move.l	BlocksPerFAT(a4),d0
	move.l	d0,FATBNum(a4)
	bsr	NewFATFlags
	move.l	FATBNum(a4),d0
	move.w	BlockShift(a4),d1
	lsl.l	d1,d0
	move.l	d0,FATBufSize(a4)
	move.l	BufMemType(a4),d1
	CALLEXEC AllocMem
	move.l	d0,FATBuffer(a4)
	bne.s	rf_start
rf_end:
	move.l	FATBuffer(a4),d0
	movem.l	(sp)+,d2-d4/a2
	rts

;- - read - - - - - - - - - - - - - - - - - - - - - - - - -

rf_start:
	move.l	d0,a2			;&target
	bclr	#3,NewFlags+1(a4)
	moveq.l	#0,d0
	move.l	FATStartL(a4),d0
	add.l	FirstBlock(a4),d0
	move.l	BlocksPerFAT(a4),d2
	move.l	d2,d1
	move.l	a2,a1
	bsr	_Read			;try all at once,..
	cmp.l	d0,d2
	beq.s	rf_ok			;..OK

	move.w	BlockShift(a4),d4
	moveq.l	#0,d2			;Block #
rf_block:
	moveq.l	#0,d3			;FAT # * BlocksPerFAT
rf_fat:
	moveq.l	#0,d0
	move.l	FATStartL(a4),d0
	add.l	d2,d0
	add.l	d3,d0
	add.l	FirstBlock(a4),d0
	moveq.l	#1,d1
	move.l	a2,a1
	bsr	_Read
	tst.l	d0			;when unreadable..
	bne.s	rf_copy

	move.l	BlocksPerFAT(a4),d0
	add.l	d0,d3			;..try next FAT copy..
	moveq.l	#0,d1
	move.b	NumFATCopies(a4),d1
	UMUL32
	cmp.l	d0,d3
	bcs.s	rf_fat

	bsr	LatchWriteFault		;never write a guessed FAT block
	moveq.l	#-1,d0			;..or in the worst case..
	move.w	BlockSize(a4),d1
	subq.w	#4,d1
rf_fill:
	move.l	d0,(a2)+		;..assume "everything fulll"
	subq.w	#4,d1
	bcc.s	rf_fill
	bra.s	rf_bnext
rf_copy:
	add.w	BlockSize(a4),a2
rf_bnext:
	addq.l	#1,d2
	cmp.l	BlocksPerFAT(a4),d2
	bcs.s	rf_block

;- - check for Amiga partition  - - - - - - - - - - - - - -

rf_ok:
	tst.w	FATType(a4)
	ble.s	rf_scan			;do this for FAT16 only

	cmp.b	#2,NumFATCopies(a4)	;2. FAT copy for..
	bcs.s	rf_scan			;..consisency check

	moveq.l	#0,d2
	move.l	FATStartL(a4),d2
	add.l	BlocksPerFAT(a4),d2	;Block # 2. FAT copy
	move.l	LastCluster(a4),d3
	addq.l	#2-1,d3
	move.w	BlockShift(a4),d1
	subq.w	#1,d1
	lsr.l	d1,d3			;# whole FAT blocks
	move.l	FATBuffer(a4),a2
rf_aloop:
	move.l	(a2),d0
	clr.b	d0
	cmp.l	#"DOS"<<8,d0
	beq.s	rf_acheck

	cmp.l	#"PFS"<<8,d0
	beq.s	rf_acheck		;these IDs..
rf_anext:
	add.w	BlockSize(a4),a2
	addq.l	#1,d2
	subq.l	#1,d3
	bgt.s	rf_aloop
	bra.s	rf_scan

rf_acheck:
	move.l	d2,d0
	bsr	ReadSingle
	tst.l	d0
	beq.s	rf_anext

	move.l	d0,a1
	move.l	a2,a0
	move.w	BlockSize(a4),d1
	lsr.w	#2,d1
rf_acloop:
	move.l	(a0)+,d0		;..could be..
	cmp.l	(a1)+,d0		;..valid FAT entries
	bne.s	rf_abreak

	subq.w	#1,d1
	bgt.s	rf_acloop
	bra.s	rf_anext

rf_abreak:
	bsr	FreeFATBuf
	bra.w	rf_end

;- - count free clusters  - - - - - - - - - - - - - - - - -

rf_scan:
	move.l	LastCluster(a4),d2
	moveq.l	#0,d3
	moveq.l	#0,d4
	tst.w	FATType(a4)
	beq.s	rf_count		;FAT12: keep the GetFATEntry-based scan

;	FAT16 fast path - the on-disk entry is a little-endian word; 0
;	means free regardless of byte order, so we can skip the per-cluster
;	GetFATEntry call (saves a bsr + ReverseW + cmp for every cluster).
	move.l	FATBuffer(a4),a0
	move.l	d2,d0
	add.l	d0,d0
	add.l	d0,a0			;a0 -> entry for LastCluster
rf_c16:
	tst.w	(a0)
	bne.s	rf_c16next
	addq.l	#1,d3
	move.l	d2,d4
rf_c16next:
	subq.l	#2,a0
	subq.l	#1,d2
	moveq.l	#2,d0
	cmp.l	d0,d2
	bcc.s	rf_c16
	bra.s	rf_cdone

rf_count:
	move.l	d2,d0
	bsr	NextFATCluster		;scan FAT..
	tst.l	d0
	bne.s	rf_cnext

	addq.l	#1,d3			;..and count free Clusters
	move.l	d2,d4			;the first free Cluster
rf_cnext:
	subq.l	#1,d2
	moveq.l	#2,d0
	cmp.l	d0,d2
	bcc.s	rf_count
rf_cdone:
	move.l	d3,FreeClusters(a4)
	move.l	d4,NextFreeCluster(a4)
	bra.w	rf_end

;- - prepare FAT32 background reading - - - - - - - - - -

rf_32bit:
	move.l	FATBuffer(a4),d0
	bne.s	rf_32init

	move.l	#8*F32B_Sizeof,d0	;8 Segments of 16 kbyte each
	move.l	d0,FATBufSize(a4)
	move.l	BufMemType(a4),d1
	CALLEXEC AllocMem
	move.l	d0,FATBuffer(a4)
	beq.w	rf_end
rf_32init:
	move.l	d0,a2
	lea	FAT32List(a4),a0
	bsr	InitList
	move.l	#F32B_Sizeof-F32B_Data,d0
	move.w	BlockShift(a4),d1
	lsr.l	d1,d0
	move.l	d0,FATBNum(a4)
	moveq.l	#8,d2
	ZCLRL_INIT d1			;MyAddHead preserves d1
rf_32iloop:
	lea	FAT32List(a4),a0
	move.l	a2,a1
	bsr	MyAddHead		;add Segments to list
	moveq.l	#-1,d0
	move.l	d0,F32B_Start(a2)	;"empty"
	ZCLRL	F32B_Flags(a2),d1
	add.w	#F32B_Sizeof,a2
	subq.w	#1,d2
	bgt.s	rf_32iloop

	ZCLRL	FreeClusters(a4),d1
	ZCLRL	NextFreeCluster(a4),d1
	ZCLRL	BackgroundData(a4),d1
	clr.w	FSInfoUnknown(a4)	;nothing written yet this session
	clr.w	FSInfoDirty(a4)

;-- clean flag set and FSInfo usable: take the count and skip the scan
	tst.w	DirtyEligible(a4)
	beq.s	rf_32scan

	bsr	ReadFSInfo
	tst.l	d0
	bmi.s	rf_32scan		;no usable cache

	move.l	d0,FreeClusters(a4)
	move.l	d1,NextFreeCluster(a4)
	moveq.l	#ID_WRITE_PROT,d0
	btst	#1,PhysFlags+1(a4)	;if allowed..
	beq.s	rf_32state

	tst.w	SoftLocked(a4)
	bne.s	rf_32state

	moveq.l	#ID_VALIDATED,d0
rf_32state:
	bsr	CheckMedia
	bne.s	rf_32scan
	move.l	d0,DiskState(a4)	;..ready at once, no scan
	bra.w	rf_end

rf_32scan:
	moveq.l	#ID_VALIDATING,d0
	move.l	d0,DiskState(a4)	;scan the huge 32bit FAT..
	clr.l	FreeClusters(a4)
	clr.l	NextFreeCluster(a4)
	lea	ScanFAT32(pc),a0
	move.l	a0,BackgroundJob(a4)	;..when idle
	bra.w	rf_end

;--- allocation bitmap access ------------------------------
; The bitmap is contiguous. Bit n of the map is cluster n+2. It is read
; through the single block buffer; changed blocks go out with the others.
; d0 <- byte offset in the bitmap;
; d0 -> &byte or 0, a0 -> &BlockBuffer, d1 -> bytes left in the block

ExBitmapByte:
	movem.l	d2-d3,-(sp)
	move.l	d0,d2
	move.l	ExBitmapLen(a4),d1
	cmp.l	d1,d0
	bcc	ebb_fail		;beyond the map
	move.l	ExBitmapClu(a4),d0
	bsr	Cluster2Block
	move.w	BlockShift(a4),d3
	move.l	d2,d1
	lsr.l	d3,d1
	add.l	d1,d0
	bsr	ReadSingle
	tst.l	d0
	beq	ebb_end
	move.l	d2,d1
	and.l	BlockMask(a4),d1
	add.l	d1,d0			;&byte
	move.l	BlockMask(a4),d2
	addq.l	#1,d2
	sub.l	d1,d2
	move.l	d2,d1			;bytes left in the block
	bra	ebb_end
ebb_fail:
	moveq.l	#0,d0
ebb_end:
	movem.l	(sp)+,d2-d3
	rts

;--- is a cluster in use -----------------------------------
; d0 <- cluster #; d0 -> 0 if free, else 1 (an unreadable map counts as used)

ExClusterUsed:
	movem.l	d1-d2/a0-a1,-(sp)
	subq.l	#2,d0
	move.l	d0,d2
	lsr.l	#3,d0
	bsr	ExBitmapByte
	tst.l	d0
	beq	ecu_used
	move.l	d0,a1
	moveq.l	#7,d1
	and.l	d2,d1
	moveq.l	#1,d0
	btst	d1,(a1)
	bne	ecu_end
	moveq.l	#0,d0
	bra	ecu_end
ecu_used:
	moveq.l	#1,d0
ecu_end:
	movem.l	(sp)+,d1-d2/a0-a1
	rts

;--- take the first free cluster of a range ----------------
; d2 <- first bit index, d3 <- end bit index (exclusive);
; d0 -> bit index (now set) or -1 if the range is full or -2 on read error

ExScanFree:
	movem.l	d4-d7/a2-a3,-(sp)
esf_block:
	cmp.l	d3,d2
	bcc	esf_none
	move.l	d2,d0
	lsr.l	#3,d0
	bsr	ExBitmapByte
	tst.l	d0
	beq	esf_error
	move.l	d0,a2
	move.l	a0,a3
	move.l	d1,d7			;bytes left in this block
	moveq.l	#7,d4
	and.l	d2,d4			;bits to skip in the first byte
esf_byte:
	cmp.l	d3,d2
	bcc	esf_none
	tst.w	d4
	bne	esf_slow		;partial first byte
	move.l	a2,d0
	and.w	#3,d0
	bne	esf_slow
	cmp.l	#4,d7
	bcs	esf_slow
	cmp.l	#-1,(a2)
	bne	esf_slow
	addq.l	#4,a2			;32 clusters in use: skip them
	add.l	#32,d2
	subq.l	#4,d7
	bne	esf_byte
	bra	esf_block
esf_slow:
	moveq.l	#0,d0
	move.b	(a2),d0
	tst.w	d4
	beq	esf_nomask
	moveq.l	#1,d5
	lsl.l	d4,d5
	subq.l	#1,d5
	or.l	d5,d0			;skipped bits count as taken
esf_nomask:
	cmp.b	#$ff,d0
	bne	esf_found
	and.l	#-8,d2
	addq.l	#8,d2			;next byte
	moveq.l	#0,d4
	addq.l	#1,a2
	subq.l	#1,d7
	bne	esf_byte
	bra	esf_block
esf_found:
	not.b	d0
	moveq.l	#0,d6
esf_bit:
	lsr.b	#1,d0
	bcs	esf_hit
	addq.l	#1,d6
	bra	esf_bit
esf_hit:
	and.l	#-8,d2
	add.l	d6,d2			;bit index
	cmp.l	d3,d2
	bcc	esf_none		;free bit lies behind the range
	moveq.l	#1,d5
	lsl.b	d6,d5
	or.b	d5,(a2)
	move.l	a2,d0
	move.l	a3,a0
	bsr	BlockChanged
	move.l	d2,d0
	bra	esf_end
esf_none:
	moveq.l	#-1,d0
	bra	esf_end
esf_error:
	moveq.l	#-2,d0
esf_end:
	movem.l	(sp)+,d4-d7/a2-a3
	rts

;--- allocate one cluster ----------------------------------
; d0 <- cluster to start looking at (hint);
; d0 -> cluster # (marked used) or -1 if full or -2 on read error

ExAllocCluster:
	movem.l	d2-d3/d6-d7,-(sp)
	move.l	LastCluster(a4),d7
	subq.l	#1,d7			;# clusters = # bits
	move.l	d0,d2
	subq.l	#2,d2
	bcc	eac_1
	moveq.l	#0,d2
eac_1:
	cmp.l	d7,d2
	bcs	eac_2
	moveq.l	#0,d2			;hint outside the volume
eac_2:
	move.l	d2,d6
	move.l	d7,d3
	bsr	ExScanFree		;hint up to the end..
	tst.l	d0
	bpl	eac_ok
	cmp.l	#-2,d0
	beq	eac_end
	moveq.l	#0,d2
	move.l	d6,d3
	bsr	ExScanFree		;..then from the beginning
	tst.l	d0
	bmi	eac_end
eac_ok:
	addq.l	#2,d0			;1. cluster has # 2
eac_end:
	movem.l	(sp)+,d2-d3/d6-d7
	rts

;--- clear the bitmap bit of a cluster ---------------------
; d0 <- cluster #;
; d0 -> BOOL success

ExBitClear:
	movem.l	d3/a2,-(sp)
	cmp.l	LastCluster(a4),d0
	bhi	ebs_fail
	subq.l	#2,d0
	bcs	ebs_fail
	moveq.l	#7,d3
	and.l	d0,d3			;bit
	lsr.l	#3,d0
	bsr	ExBitmapByte
	tst.l	d0
	beq	ebs_fail
	move.l	d0,a2
	bclr	d3,(a2)
	move.l	a2,d0
	bsr	BlockChanged
	moveq.l	#TRUE,d0
	bra	ebs_end
ebs_fail:
	moveq.l	#FALSE,d0
ebs_end:
	movem.l	(sp)+,d3/a2
	rts

;--- turn the virtual chain of a contiguous object into a FAT chain
; d0 <- cluster # somewhere in the run;
; d0 -> BOOL success; objects with a FAT chain pass unchanged

ExMaterialize:
	movem.l	d2-d6/a2,-(sp)
	move.l	d0,d2
	move.l	VolumeNode(a4),d0
	beq	emt_ok
	move.l	d0,a2
	move.l	XDOL_XLockList(a2),a2
emt_loop:
	tst.l	(a2)
	beq	emt_ok			;no contiguous object: nothing to do
	tst.b	XL_MSDE+MSDE_unused1(a2)
	beq	emt_next
	move.l	XL_MSDE+MSDE_FSize(a2),d0
	move.l	XL_MSDE+XMSDE_SizeHi(a2),d1
	bsr	ExClusters
	move.l	d0,d3			;clusters in the run
	moveq.l	#0,d4
	move.w	XL_MSDE+MSDE_1H(a2),d4
	swap	d4
	move.w	XL_MSDE+MSDE_1L(a2),d4	;first cluster
	move.l	d2,d1
	sub.l	d4,d1
	bcs	emt_next
	cmp.l	d3,d1
	bcs	emt_found
emt_next:
	move.l	(a2),a2
	bra	emt_loop
emt_found:
	move.l	d3,d5
	subq.l	#1,d5			;links to write
	move.l	d4,d6
emt_link:
	tst.l	d5
	beq	emt_last
	move.l	d6,d0
	move.l	d6,d1
	addq.l	#1,d1
	bsr	PutFATEntry
	tst.l	d0
	beq	emt_fail
	addq.l	#1,d6
	subq.l	#1,d5
	bra	emt_link
emt_last:
	move.l	d6,d0
	moveq.l	#-1,d1
	bsr	PutFATEntry
	tst.l	d0
	beq	emt_fail
	clr.b	XL_MSDE+MSDE_unused1(a2)	;now an ordinary chain
	move.l	XL_Parent(a2),d0
	beq	emt_ok
	move.l	d0,a0
	or.w	#$8000,XL_Flags(a0)
emt_ok:
	moveq.l	#TRUE,d0
	bra	emt_end
emt_fail:
	moveq.l	#FALSE,d0
emt_end:
	movem.l	(sp)+,d2-d6/a2
	rts

;--- count free clusters in the allocation bitmap ----------
; Background job like ScanFAT32; BackgroundData = byte offset.

ScanExBitmap:
	movem.l	d2-d7/a2-a3,-(sp)
	move.l	ExBitmapLen(a4),a3
	subq.l	#1,a3			;offset of the last byte
	move.l	BackgroundData(a4),d2
	move.l	FreeClusters(a4),d3
	move.l	NextFreeCluster(a4),d4
seb_block:
	bsr	CheckMedia
	bne	seb_abort
	tst.w	DiskChanged(a4)
	bne	seb_abort		;card gone: abandon
	tst.w	PleaseUnmount(a4)
	bne	seb_abort
	move.l	ExBitmapLen(a4),d5
	sub.l	d2,d5			;bytes to go
	bls	seb_finished
	move.l	ExBitmapClu(a4),d0
	bsr	Cluster2Block
	move.l	d2,d1
	move.w	BlockShift(a4),d6
	lsr.l	d6,d1
	add.l	d1,d0			;Block # of bitmap
	bsr	ReadSingle
	tst.l	d0
	beq	seb_abort		;failed read never validates
	move.l	d0,a2
	move.l	d2,d1
	and.l	BlockMask(a4),d1
	add.l	d1,a2			;&bitmap byte
	move.l	BlockMask(a4),d6
	addq.l	#1,d6
	sub.l	d1,d6			;bytes left in block
	cmp.l	d5,d6
	bls	seb_len
	move.l	d5,d6			;..or in bitmap
seb_len:
	subq.l	#1,d6
seb_byte:
	move.l	a2,d0
	and.w	#3,d0
	bne	seb_slow
	cmp.l	#3,d6
	bcs	seb_slow		;less than 4 bytes left in the block
	move.l	d2,d0
	addq.l	#4,d0
	cmp.l	a3,d0
	bhi	seb_slow		;the last byte is in reach
	move.l	(a2),d0
	addq.l	#1,d0
	beq	seb_skip4		;32 clusters in use
	subq.l	#1,d0
	bne	seb_slow
	tst.l	d4
	bne	seb_free32
	move.l	d2,d4
	lsl.l	#3,d4
	addq.l	#2,d4			;1. cluster has # 2
seb_free32:
	add.l	#32,d3			;32 free clusters
seb_skip4:
	addq.l	#4,a2
	addq.l	#4,d2
	subq.l	#4,d6
	bpl	seb_byte
	bra	seb_blockend
seb_slow:
	moveq.l	#0,d0
	move.b	(a2)+,d0
	cmp.l	a3,d2
	bne	seb_nopad
	move.l	LastCluster(a4),d1	;last byte: bits beyond..
	subq.l	#1,d1			;..the cluster count are padding
	and.w	#7,d1
	beq	seb_nopad
	moveq.l	#-1,d7
	lsl.b	d1,d7
	or.b	d7,d0
seb_nopad:
	cmp.b	#$ff,d0
	beq	seb_bnext		;all allocated
	not.b	d0			;1 = free
	moveq.l	#0,d7			;bit index
	tst.l	d4
	bne	seb_count
seb_first:
	lsr.b	#1,d0			;look for the first free cluster
	bcs	seb_hit
	addq.l	#1,d7
	bra	seb_first
seb_hit:
	move.l	d2,d4
	lsl.l	#3,d4
	add.l	d7,d4
	addq.l	#2,d4			;1. cluster has # 2
	addq.l	#1,d3
	addq.l	#1,d7
seb_count:
	tst.b	d0
	beq	seb_bnext
	lsr.b	#1,d0
	bcc	seb_count
	addq.l	#1,d3
	bra	seb_count
seb_bnext:
	addq.l	#1,d2
	dbf	d6,seb_byte
seb_blockend:
	ifd	RECORDLOCKING
	tst.l	RecordList(a4)
	bne	seb_save		;a waiting lock may time out
	endif
	move.l	pr_MsgPort(a4),a0
	add.w	#MP_MsgList,a0
	move.l	(a0)+,d0
	cmp.l	d0,a0
	beq	seb_block		;nothing queued: next block
seb_save:
	bsr	CheckMedia
	bne	seb_abort
	move.l	d2,BackgroundData(a4)
	move.l	d3,FreeClusters(a4)
	move.l	d4,NextFreeCluster(a4)
	movem.l	(sp)+,d2-d7/a2-a3
	rts

seb_abort:
	clr.l	BackgroundJob(a4)
	movem.l	(sp)+,d2-d7/a2-a3
	rts

seb_finished:
	bsr	CheckMedia
	bne	seb_abort
	clr.l	BackgroundJob(a4)
	moveq.l	#ID_WRITE_PROT,d0
	tst.l	ExUpper(a4)
	beq	seb_state		;no up-case table: read only
	btst	#1,PhysFlags+1(a4)	;if allowed..
	beq	seb_state
	tst.w	SoftLocked(a4)
	bne	seb_state
	moveq.l	#ID_VALIDATED,d0
seb_state:
	move.l	d0,DiskState(a4)	;..give write permission
	tst.l	d4
	bne	seb_save
	moveq.l	#2,d4			;"everything full"
	bra	seb_save

;--- 32bit FAT background reading --------------------------

ScanFAT32:
	movem.l	d2-d6,-(sp)
	move.l	BackgroundData(a4),d2	;Index of entry
	move.l	FreeClusters(a4),d3	;determine..
	move.l	NextFreeCluster(a4),d4	;..free space
	move.l	LastCluster(a4),d5
	addq.l	#1,d5
	sub.l	d2,d5			;# entries to go
sf32_block:
	bsr	CheckMedia
	bne.w	sf32_abort
	tst.w	DiskChanged(a4)		;card gone/swapped..
	bne.w	sf32_abort		;..abandon the scan, dont read
	tst.w	PleaseUnmount(a4)	;unmount latched..
	bne.w	sf32_abort		;..abandon the scan
	move.l	d2,d0
	moveq.l	#0,d1
	bsr	MoveFATWindow
	tst.l	d0
	beq.w	sf32_abort		;failed read never validates

	move.l	d0,a0			;&FAT window
	move.l	#$ffffff0f,d1
	move.l	#(F32B_Sizeof-F32B_Data)/4,d6
	sub.l	d6,d5
	bcc.s	sf32_pre		;scan to end of window..

	add.l	d5,d6			;..or FAT
	moveq.l	#0,d5
sf32_pre:
	subq.l	#1,d6			;dbf counts down through -1
	bmi.s	sf32_wdone		;defensive: empty window
	tst.l	d4
	bne.s	sf32_seen		;first free cluster already known

; scan until the first free cluster is known, then switch to sf32_seen
sf32_entry:
	move.l	(a0)+,d0
	and.l	d1,d0			;mask out Flags
	bne.s	sf32_next

	addq.l	#1,d3			;1 more free Cluster..
	move.l	d2,d4			;..and also the first free one
	beq.s	sf32_next		;index 0 still reads as "not found"

	addq.l	#1,d2
	dbf	d6,sf32_seen
	bra.s	sf32_wdone
sf32_next:
	addq.l	#1,d2
	dbf	d6,sf32_entry
	bra.s	sf32_wdone

; first free cluster known: count only
sf32_seen:
	move.l	(a0)+,d0
	and.l	d1,d0
	bne.s	sf32_snext

	addq.l	#1,d3
sf32_snext:
	addq.l	#1,d2
	dbf	d6,sf32_seen
sf32_wdone:

	tst.l	d5
	ble.s	sf32_finished		;all done!!!

	tst.w	DiskChanged(a4)
	bne.s	sf32_abort		;on disk change: abandon (dont reschedule)
	tst.w	PleaseUnmount(a4)
	bne.s	sf32_abort		;unmount latched: abandon

	ifd	RECORDLOCKING
	tst.l	RecordList(a4)
	bne.s	sf32_end		;a waiting lock may time out
	endif
	move.l	pr_MsgPort(a4),a0
	add.w	#MP_MsgList,a0
	move.l	(a0)+,d0
	cmp.l	d0,a0
	beq.w	sf32_block		;..incoming order interrupt here
sf32_end:
	bsr	CheckMedia
	bne.s	sf32_abort
	move.l	d2,BackgroundData(a4)
	move.l	d3,FreeClusters(a4)
	move.l	d4,NextFreeCluster(a4)
	movem.l	(sp)+,d2-d6
	rts

;-- card gone or unmount in progress: stop validating for good so the idle
;   loop can reach IdentifyDisk (media swap) or teardown (unmount). Unlike
;   sf32_end this clears BackgroundJob instead of rescheduling, and unlike
;   sf32_finished it leaves DiskState alone (re-derived on the change signal).
sf32_abort:
	clr.l	BackgroundJob(a4)
	movem.l	(sp)+,d2-d6
	rts

sf32_finished:
	bsr	CheckMedia
	bne.s	sf32_abort
	clr.l	BackgroundJob(a4)	;work done.
	move.w	#1,FSInfoDirty(a4)
	or.w	#2,NewFlags(a4)	;publish only a complete count
	moveq.l	#ID_WRITE_PROT,d0
	btst	#1,PhysFlags+1(a4)	;if allowed..
	beq.s	sf32_2

	tst.w	SoftLocked(a4)
	bne.s	sf32_2

	moveq.l	#ID_VALIDATED,d0
sf32_2:
	move.l	d0,DiskState(a4)	;..give write permission
	tst.l	d4
	bne.s	sf32_end

	moveq.l	#2,d4			;for the rare case "everything full"
	bra.s	sf32_end

;--- write -------------------------------------------------

WF32_TABLE	= -9*4

WriteFAT:
	movem.l	d2-d7/a2-a3,-(sp)
	tst.l	FATBuffer(a4)
	beq.w	wf_end			;??

	btst	#3,NewFlags+1(a4)
	beq.w	wf_end
	bsr	MarkFSInfoUnknown		;also reached from MoveFATWindow
	tst.l	d0
	beq.w	wf_fail

	tst.w	FATType(a4)
	bmi.w	wf_32bit

	moveq.l	#0,d2
	move.l	FATStartL(a4),d2
	add.l	FirstBlock(a4),d2
	move.l	d2,a2			;Start Block #
	move.b	NumFATCopies(a4),d3
	beq.w	wf_end			;???!!

	move.l	FATBNum(a4),d4
	beq.w	wf_end			;!!!!!

	tst.l	FATFlags(a4)
	bne.s	wf_select

wf_all:
	move.l	d2,d0
	move.l	d4,d1
	move.l	FATBuffer(a4),a0
	bsr	WriteBlocksChecked	;write whole window at once
	tst.l	d0
	beq.w	wf_fail
	add.l	BlocksPerFAT(a4),d2
	subq.b	#1,d3
	bgt.s	wf_all
	bra.s	wf_end

wf_select:
	move.l	a2,d2			;Start block # of this FAT copy
	move.l	FATFlags(a4),a3		;the "changed" Flags
	move.l	d4,d5			;blocks/FAT
	moveq.l	#0,d7			;Bits/Byte
	moveq.l	#0,d1			;# changed blocks
	bra.s	wf_sskip3
wf_sskip1:
	subq.w	#1,d7
	bgt.s	wf_sskip2

	move.b	(a3)+,d6
	moveq.l	#8,d7
wf_sskip2:
	lsr.b	#1,d6
	bcs.s	wf_scount3		;skip unchanged..

	addq.l	#1,d2
wf_sskip3:
	subq.l	#1,d5
	bpl.s	wf_sskip1		;..blocks

	add.l	FATBNum(a4),a2
	subq.b	#1,d3
	bgt.s	wf_select		;next FAT copy

	move.l	FATFlags(a4),a0
	move.l	FATBNum(a4),d0
	addq.l	#7,d0
	lsr.l	#3,d0
wf_clearflags:
	clr.b	(a0)+			;"done!!!"
	subq.l	#1,d0
	bgt.s	wf_clearflags
wf_end:
	and.w	#~8,NewFlags(a4)	;"FAT now unchanged"
	moveq.l	#-1,d0
	bra.s	wf_return
wf_fail:
	moveq.l	#0,d0
wf_return:
	movem.l	(sp)+,d2-d7/a2-a3
	rts

wf_scount1:
	subq.w	#1,d7
	bgt.s	wf_scount2

	move.b	(a3)+,d6
	moveq.l	#8,d7
wf_scount2:
	lsr.b	#1,d6
	bcc.s	wf_sflush		;changed blocks..
wf_scount3:
	addq.l	#1,d1			;..counted and..
	subq.l	#1,d5
	bpl.s	wf_scount1
wf_sflush:
	move.l	d1,-(sp)
	move.l	d2,d0
	sub.l	a2,d0			;FATBuffer Block Offset
	move.w	BlockShift(a4),d1
	lsl.l	d1,d0			;FATBuffer Byte Offset
	add.l	FATBuffer(a4),d0
	move.l	d0,a0			;&source
	move.l	(sp)+,d1
	move.l	d2,d0
	add.l	d1,d2
	bsr	WriteBlocksChecked			;..written at once
	tst.l	d0
	beq.w	wf_fail
	moveq.l	#0,d1
	addq.l	#1,d2
	bra.s	wf_sskip3

wf_32bit:
	link.w	a5,#WF32_TABLE
	move.l	FAT32List(a4),a0
	lea	WF32_TABLE(a5),a1
wf32_list:
	tst.l	F32B_Flags(a0)		;the changed Cache Segments..
	beq.s	wf32_lnext

	move.l	a0,(a1)+		;..counted and..
wf32_lnext:
	move.l	(a0),a0
	tst.l	(a0)
	bne.s	wf32_list

	clr.l	(a1)
wf32_bubble:
	moveq.l	#0,d2
	lea	WF32_TABLE(a5),a2
	move.l	(a2)+,a1
wf32_bloop:
	move.l	a1,a0
	move.l	(a2)+,d1
	beq.s	wf32_bcheck

	move.l	d1,a1
	move.l	F32B_Start(a1),d1
	cmp.l	F32B_Start(a0),d1
	bcc.s	wf32_bloop		;..sorted by Block..

	move.l	a1,-8(a2)
	move.l	a0,-4(a2)
	move.l	a0,a1			;..numbers
	moveq.l	#1,d2
	bra.s	wf32_bloop
wf32_bcheck:
	tst.w	d2
	bne.s	wf32_bubble

	moveq.l	#0,d4
	move.l	FATStartL(a4),d4
	add.l	FirstBlock(a4),d4
	move.b	NumFATCopies(a4),d5
	beq.s	wf32_done		;??
wf32_fat:
	lea	WF32_TABLE(a5),a3
wf32_chunk:
	move.l	(a3)+,d0
	beq.s	wf32_fnext		;all Segments done

	move.l	d0,a2			;&FAT32Buffer
	move.l	F32B_Start(a2),d2
	move.w	BlockShift(a4),d1
	subq.w	#2,d1
	lsr.l	d1,d2			;FAT Block Offset
	move.l	F32B_Flags(a2),d6
	moveq.l	#0,d7			;Segment Block Offset
wf32_skip:
	moveq.l	#0,d3
	lsr.l	#1,d6
	bcs.s	wf32_count		;unchanged..
	beq.s	wf32_chunk

	addq.l	#1,d7			;..blocks
	bra.s	wf32_skip
wf32_count:
	addq.l	#1,d3			;count changed blocks..
	lsr.l	#1,d6
	bcs.s	wf32_count

	move.l	d7,d0
	move.w	BlockShift(a4),d1
	lsl.l	d1,d0			;Segment Byte Offset
	lea	F32B_Data(a2),a0
	add.l	d0,a0			;&source
	move.l	d2,d0
	add.l	d4,d0
	add.l	d7,d0
	move.l	d3,d1
	bsr	WriteBlocksChecked
	tst.l	d0
	beq.w	wf32_fail
	add.l	d3,d7
	addq.l	#1,d7
	bra.s	wf32_skip
wf32_fnext:
	add.l	BlocksPerFAT(a4),d4
	subq.b	#1,d5
	bgt.s	wf32_fat
wf32_done:
	lea	WF32_TABLE(a5),a0
	ZCLRL_INIT d1
wf32_clear:
	move.l	(a0)+,d0
	beq.s	wf32_end

	move.l	d0,a1
	ZCLRL	F32B_Flags(a1),d1	;"unchanged"
	bra.s	wf32_clear
wf32_end:
	unlk	a5
	bra.w	wf_end

wf32_fail:
	unlk	a5
	bra.w	wf_fail

; d0 = block, d1 = count, a0 = data; -> BOOL, preserving d1.
WriteBlocksChecked:
	move.l	d1,-(sp)
	bsr	_Write
	move.l	(sp)+,d1
	cmp.l	d1,d0
	seq	d0
	ext.w	d0
	ext.l	d0
	rts

;--- free --------------------------------------------------

FreeFATBuf:
	bsr	ExFreeUpper
	bsr	FreeFATFlags
	move.l	FATBuffer(a4),d1
	beq.s	ffb_end

	move.l	d1,a1
	move.l	FATBufSize(a4),d0
	CALLEXEC FreeMem
	clr.l	FATBuffer(a4)
	lea	FAT32List(a4),a0
	bsr	InitList
	bclr	#3,NewFlags+1(a4)
ffb_end:
	rts

;--- move FAT 32 access window -----------------------------
; d0 <- Index
; d1 <- 0 (read only), -1 (mark as changed)
; d0 -> &entry or 0

MFW_MASK	= (F32B_Sizeof-F32B_Data)/4-1

MoveFATWindow:
	movem.l	d2-d5/a2,-(sp)
	bsr	CheckMedia
	bne.w	mfw_fail
	move.l	d0,d2			;Index
	move.l	d1,d3			;mode
	and.w	#~MFW_MASK,d0
	move.l	d0,d5
	eor.l	d0,d2
	move.l	FAT32List(a4),a2
	cmp.l	F32B_Start(a2),d0
	beq.w	mfw_first

	move.l	(a2),d1
	bra.s	mfw_snext
mfw_search:
	cmp.l	F32B_Start(a2),d0
	beq.w	mfw_found
mfw_snext:
	move.l	d1,a2
	move.l	(a2),d1
	bne.s	mfw_search

	move.l	FAT32List+8(a4),a2
	tst.l	F32B_Flags(a2)
	beq.s	mfw_read
	tst.w	WriteFault(a4)
	beq.s	mfw_write
mfw_clean:
	move.l	4(a2),a2		;take one that needs no writing
	tst.l	4(a2)
	beq.w	mfw_fail		;there is none
	tst.l	F32B_Flags(a2)
	bne.s	mfw_clean
	bra.s	mfw_read
mfw_write:
	bsr	WriteFAT
	tst.l	d0
	beq.w	mfw_fail
mfw_read:
	move.l	d5,F32B_Start(a2)
	move.w	BlockShift(a4),d1
	subq.w	#2,d1
	lsr.l	d1,d5			;FAT Block Offset
	moveq.l	#0,d4
	move.l	FATStartL(a4),d4
	add.l	FirstBlock(a4),d4
	add.l	d5,d4			;absolute Block #
	neg.l	d5
	add.l	BlocksPerFAT(a4),d5	;to the end of FAT..
	move.l	FATBNum(a4),d0
	cmp.l	d5,d0
	bcc.s	mfw_r1

	move.l	d0,d5			;..or buffer segment
mfw_r1:
	move.b	NumFATCopies(a4),d3
	beq.s	mfw_rfill		;???
mfw_rtry:
	move.l	d4,d0
	move.l	d5,d1
	lea	F32B_Data(a2),a1
	bsr	_Read
	cmp.l	d0,d5
	beq.s	mfw_found

	add.l	BlocksPerFAT(a4),d4
	subq.b	#1,d3
	bgt.s	mfw_rtry		;in the worst case..
mfw_rfill:
	bsr	LatchWriteFault		;never modify a guessed FAT segment
	move.l	#-1,F32B_Start(a2)
	bra.w	mfw_fail
mfw_found:
	move.l	a2,a1
	bsr	MyRemove
	lea	FAT32List(a4),a0
	move.l	a2,a1
	bsr	MyAddHead
mfw_first:
	lsl.l	#2,d2			;Segment Byte Offset
	tst.w	d3
	bpl.s	mfw_ok

	move.l	d2,d0
	move.w	BlockShift(a4),d1
	lsr.l	d1,d0			;Segment Block Offset
	move.l	F32B_Flags(a2),d1
	bset	d0,d1			;"Block changed"
	move.l	d1,F32B_Flags(a2)
mfw_ok:
	moveq.l	#F32B_Data,d0
	add.l	d2,d0
	add.l	a2,d0
	bra.s	mfw_end
mfw_fail:
	moveq.l	#0,d0
mfw_end:
	movem.l	(sp)+,d2-d5/a2
	rts

;--- read entry --------------------------------------------
; d0 <- ULONG Cluster #;
; d0 -> next cluster, normalized FAT marker, or FAT_READ_ERROR.
FAT_READ_ERROR	= -10		;distinct from bad (-9) and EOC (-8..-1)

; d1 <- FAT index; a0 -> &entry, d0 -> entry as on disk (FAT32 and exFAT).
; A hit in the most recent window skips MoveFATWindow, not the media check.
FATEntry32	macro
	move.l	MediaGeneration(a4),d0
	cmp.l	MountGeneration(a4),d0
	bne	fe32_slow\@
	move.l	FAT32List(a4),a0
	move.l	d1,d0
	and.w	#~MFW_MASK,d0
	cmp.l	F32B_Start(a0),d0
	bne	fe32_slow\@
	eor.l	d0,d1			;index in the window
	lsl.l	#2,d1
	lea	F32B_Data(a0,d1.l),a0
	move.l	(a0),d0
	bra	fe32_done\@
fe32_slow\@:
	move.l	d1,d0
	moveq.l	#0,d1
	bsr	MoveFATWindow		;32bit entries
	tst.l	d0
	beq	gfe_error
	move.l	d0,a0
	move.l	(a0),d0
fe32_done\@:
	endm

ncl_bad:
	move.w	#225,ErrorNum(a4)	;damaged chain
	moveq.l	#FAT_READ_ERROR,d0
	rts

gfe_err1:
	bra	gfe_error

GetFATEntry:
	move.l	d0,d1			;FAT Index
	move.l	FATBuffer(a4),d0
	beq	gfe_err1

	move.l	d0,a0			;&FAT
	move.w	FATType(a4),d0
	bgt	gfe_16bit
	addq.w	#1,d0
	beq	gfe_32bit
	bmi	gfe_exfat
	bra	gfe_12bit

NextCluster:
	BADCLUSTER d0,d1,ncl_bad
NextClusterOk:				;the caller has checked the cluster #
	move.l	d0,d1			;FAT Index
	move.l	FATBuffer(a4),d0
	beq	gfe_error

	move.l	d0,a0			;&FAT
	move.w	FATType(a4),d0
	addq.w	#1,d0
	beq	gfe_32bit
	lsr.w	#1,d0			;2 = FAT16, 1 = FAT12, -1 = exFAT
	bcc	gfe_16bit
	beq	gfe_12bit
	move.l	d1,d0
	bra	NextClusterEx

NextFATCluster:				;GetFATEntry for FAT volumes only
	move.l	d0,d1			;FAT Index
	move.l	FATBuffer(a4),d0
	beq	gfe_err1

	move.l	d0,a0			;&FAT
	tst.w	FATType(a4)
	beq	gfe_12bit
	bpl	gfe_16bit
gfe_32bit:
	FATEntry32
	and.b	#$0f,d0			;only 28bit are actually used
	ReverseL d0
	cmp.l	#$0ffffff7,d0
	bcs.s	gfe_end
	bra.s	gfe_special

gfe_16bit:
	add.l	d1,d1			;16bit entries
	add.l	d1,a0
	moveq.l	#0,d0
	move.w	(a0),d0
	ReverseW d0
	cmp.w	#$fff7,d0
	bcs.s	gfe_end
	bra.s	gfe_special

gfe_12bit:
	move.w	d1,d0			;12bit entries
	add.w	d0,a0
	lsr.w	#1,d0
	add.w	d0,a0
	ReadLE_W 0,a0,d0		;LE word holding the 12bit entry
	lsr.w	#1,d1
	bcc.s	gfe_12l

	lsr.w	#4,d0
	bra.s	gfe_12c
gfe_12l:
	and.w	#$fff,d0
gfe_12c:
	cmp.w	#$ff7,d0
	bcs.s	gfe_end

gfe_special:
	moveq.l	#$fffffff0,d1
	or.l	d1,d0			;Cluster # with special meaning
gfe_end:
	rts

gfe_error:
	bsr	LatchWriteFault		;never let stale disk-full status mask FAT failure
	moveq.l	#FAT_READ_ERROR,d0
	bra.s	gfe_end
gfe_exfat:
	FATEntry32
	ReverseL d0			;all 32 bit are used
	cmp.l	#$fffffff7,d0
	bcs	gfe_end
	rts				;bad cluster or end of chain

;--- next cluster of an exFAT object -----------------------
; Contiguous objects (MSDE_unused1 = 1) have no FAT entries. Their
; runs come from the XLocks of the volume, which every reader holds.
; d0 <- ULONG Cluster #;
; d0 -> next cluster, end marker -1 or FAT_READ_ERROR

NextClusterEx:
	movem.l	d2-d4/a2,-(sp)
	move.l	d0,d2
	move.l	VolumeNode(a4),d0
	beq	ncx_fat
	move.l	d0,a2
	move.l	XDOL_XLockList(a2),a2
ncx_loop:
	tst.l	(a2)
	beq	ncx_fat			;list end
	tst.b	XL_MSDE+MSDE_unused1(a2)
	beq	ncx_next
	move.l	XL_MSDE+MSDE_FSize(a2),d0
	move.l	XL_MSDE+XMSDE_SizeHi(a2),d1
	bsr	ExClusters
	move.l	d0,d3			;clusters in the run
	moveq.l	#0,d4
	move.w	XL_MSDE+MSDE_1H(a2),d4
	swap	d4
	move.w	XL_MSDE+MSDE_1L(a2),d4	;first cluster
	move.l	d2,d1
	sub.l	d4,d1			;index in run
	bcs	ncx_next
	cmp.l	d3,d1
	bcc	ncx_next		;beyond the run
	addq.l	#1,d1
	cmp.l	d3,d1
	beq	ncx_eoc			;last cluster of the run
	move.l	d2,d0
	addq.l	#1,d0
	bra	ncx_end
ncx_eoc:
	moveq.l	#-1,d0
	bra	ncx_end
ncx_next:
	move.l	(a2),a2
	bra	ncx_loop
ncx_fat:
	move.l	d2,d0
	bsr	GetFATEntry
ncx_end:
	movem.l	(sp)+,d2-d4/a2
	rts

;--- 64-bit sizes and positions ----------------------------
; d0 <- size low, d1 <- size high;
; d0 -> clusters, rounded up (never more than 2^32-1)

ExClusters:
	movem.l	d2-d3,-(sp)
	move.l	d0,d2
	and.l	ClusterMask(a4),d2	;partial last cluster?
	bsr	ExShr64
	tst.l	d2
	beq	exc_end
	addq.l	#1,d0
	bne	exc_end
	subq.l	#1,d0
exc_end:
	movem.l	(sp)+,d2-d3
	rts

; d0 <- position low, d1 <- position high;
; d0 -> cluster index (position / ClusterSize)

ExPos2Idx:
ExShr64:
	move.l	d3,-(sp)
	move.w	BlockShift(a4),d3
	add.w	ClusterShift(a4),d3
	lsr.l	d3,d0
	neg.w	d3
	add.w	#32,d3
	lsl.l	d3,d1
	or.l	d1,d0
	move.l	(sp)+,d3
	rts

; a2 <- &FileHandleExtension;
; d0 -> bytes from current position to end of file, at most 2^31-1

ExRestLength:
	move.l	XFH_XLock(a2),a0
	move.l	XL_MSDE+MSDE_FSize(a0),d0
	move.l	XL_MSDE+XMSDE_SizeHi(a0),d1
	cmp.w	#-2,FATType(a4)
	beq	exr_64
	sub.l	XFH_CurrentPos(a2),d0	;FAT: 32-bit only
	rts
exr_64:
	sub.l	XFH_CurrentPos(a2),d0
	move.l	d2,-(sp)		;move keeps X
	move.l	XFH_PosHi(a2),d2
	subx.l	d2,d1
	move.l	(sp)+,d2
	tst.l	d1
	bmi	exr_zero		;position beyond end
	bne	exr_max
	tst.l	d0
	bpl	exr_end
exr_max:
	move.l	#$7fffffff,d0		;more than 2 Gbyte left
exr_end:
	rts
exr_zero:
	moveq.l	#0,d0
	rts

;--- write entry -------------------------------------------
; d0 <- ULONG Cluster #
; d1 <- ULONG new next Cluster #
; d0 -> BOOL success

PutFATEntry:
	cmp.l	LastCluster(a4),d0
	bhi	pfe_bad
	cmp.l	#2,d0
	bcs	pfe_bad
PutFATEntryOk:				;the caller has checked the cluster #
	cmp.w	#-2,FATType(a4)
	beq	pfe_exfat
PutFATEntryF:				;PutFATEntry for FAT volumes only
	move.l	d2,-(sp)
	bsr	CheckWriteMedia
	bne.w	pfe_error
	move.l	d1,d2			;new contents
	move.l	d0,d1			;FAT Index
	move.l	FATBuffer(a4),d0
	beq.w	pfe_error

	move.l	d0,a0			;&FAT
	move.w	FATType(a4),d0
	beq.s	pfe_12bit
	bpl.s	pfe_16bit
	move.l	d1,d0
	moveq.l	#-1,d1
	bsr	MoveFATWindow		;32bit entries
	tst.l	d0
	beq.w	pfe_error
	move.l	d0,a0
	ReverseL d2
	and.b	#$0f,d2			;only 28bit are actually used
	move.l	(a0),d0
	and.l	#$f0,d0			;keep 4 Flag bits
	or.l	d2,d0
	move.l	d0,(a0)
	bra.s	pfe_ok

pfe_exfat:
	move.l	d2,-(sp)
	bsr	CheckWriteMedia
	bne	pfe_error
	move.l	d1,d2
	tst.l	FATBuffer(a4)
	beq	pfe_error
	moveq.l	#-1,d1
	bsr	MoveFATWindow
	tst.l	d0
	beq	pfe_error
	move.l	d0,a0
	ReverseL d2
	move.l	d2,(a0)			;all 32 bit are used
	bra	pfe_ok

pfe_16bit:
	add.l	d1,d1			;16bit entries
	add.l	d1,a0
	ReverseW d2
	move.w	d2,(a0)
	move.l	FATFlags(a4),d0
	beq.s	pfe_ok			;safety

	move.l	d0,a0
	move.w	BlockShift(a4),d0
	lsr.l	d0,d1			;Block # in FAT
	moveq.l	#7,d0
	and.l	d1,d0
	lsr.l	#3,d1
	add.l	d1,a0
	bset	d0,(a0)			;"this FAT-Block changed"
	bra.s	pfe_ok

pfe_12bit:
	move.w	d1,d0			;12bit entries
	add.w	d0,a0
	lsr.w	#1,d0
	add.w	d0,a0
	and.w	#$fff,d2
	lsr.w	#1,d1
	bcc.s	pfe_12l

	ror.w	#4,d2
	move.b	d2,1(a0)
	moveq.l	#$f,d1
	bra.s	pfe_12end
pfe_12l:
	move.b	d2,(a0)+
	moveq.l	#-16,d1			;= $f0.b
pfe_12end:
	and.b	(a0),d1
	ror.w	#8,d2
	or.b	d1,d2
	move.b	d2,(a0)

pfe_ok:
	or.w	#8,NewFlags(a4)		;"FAT changed"
	moveq.l	#TRUE,d0
pfe_end:
	move.l	(sp)+,d2
	rts
pfe_error:
	bsr	LatchWriteFault		;failed mutation also invalidates scan success
	moveq.l	#FALSE,d0
	bra.s	pfe_end
pfe_bad:
	bsr	LatchWriteFault
	moveq.l	#FALSE,d0
	rts

;--- append 1 cluster to chain -----------------------------
; d0 <- ULONG Start Cluster # or 0;
; d0 -> ULONG new Cluster # or -1;

ExtendChain:
	movem.l	d2-d5,-(sp)
	move.l	d0,d2
	beq.s	xch_add			;start new chain
	move.l	LastCluster(a4),d5
	subq.l	#1,d5			;at most this many data clusters
xch_search:
	subq.l	#1,d5
	bmi.s	xch_corrupt		;cycle: no end within volume size
	cmp.l	#2,d2
	bcs.s	xch_corrupt
	cmp.l	LastCluster(a4),d2
	bhi.s	xch_corrupt		;never index FAT outside data clusters
	move.l	d2,d0
	bsr	NextClusterOk
	cmp.l	#FAT_READ_ERROR,d0
	beq.s	xch_readfail
	cmp.l	#$fffffff8,d0		;only end markers terminate a valid chain
	bcc.s	xch_add

	move.l	d0,d2
	bra.s	xch_search
xch_corrupt:
	move.w	#225,ErrorNum(a4)	;ERROR_NOT_A_DOS_DISK: broken chain
xch_readfail:
	moveq.l	#-1,d2
	bra.w	xch_end			;no allocation state changed yet
xch_add:
	cmp.w	#-2,FATType(a4)
	beq	xch_exfat
	subq.l	#1,FreeClusters(a4)
	bcs.s	xch_error		;Disk full

	move.l	LastCluster(a4),d3
	addq.l	#1,d3
;	Visit each data cluster at most once, even if FreeClusters is stale.
	move.l	d3,d5
	subq.l	#2,d5
	move.l	d2,d4			;# predictor
	bgt.s	xch_loop

	move.l	NextFreeCluster(a4),d2
	subq.l	#1,d2
xch_loop:
	subq.l	#1,d5
	bmi.s	xch_error
	addq.l	#1,d2			;scan pred+1 ~ n-1..
	cmp.l	d3,d2
	bcs.s	xch_2

	moveq.l	#2,d2			;..then 2 ~ pred-1..
xch_2:
	move.l	d2,d0
	bsr	NextFATCluster
	cmp.l	#FAT_READ_ERROR,d0
	beq.s	xch_scanfail
	tst.l	d0			;..for free Clusters
	bne.s	xch_loop

	move.l	d2,d0
	moveq.l	#-1,d1
	bsr	PutFATEntryF		;found Cluster = "end of chain"
	tst.l	d0
	beq.s	xch_scanfail
	move.l	d2,NextFreeCluster(a4)

	move.l	d4,d0
	ble.s	xch_end			;if predictor valid,..

	move.l	d2,d1
	bsr	PutFATEntryF		;..append there
	tst.l	d0
	beq.w	xch_readfail		;new cluster remains allocated on link failure
xch_end:
	move.l	d2,d0
	movem.l	(sp)+,d2-d5
	rts

xch_error:
	move.w	#221,ErrorNum(a4)
xch_scanfail:
	addq.l	#1,FreeClusters(a4)	;revoke subtraction, retain read error
	moveq.l	#-1,d2			;"error"
	bra.s	xch_end

;	exFAT: contiguous objects get their FAT chain first, then the
;	allocation bitmap supplies the new cluster.
xch_exfat:
	tst.l	d2
	ble	xch_xnew
	move.l	d2,d0
	bsr	ExMaterialize
	tst.l	d0
	beq	xch_readfail
xch_xnew:
	subq.l	#1,FreeClusters(a4)
	bcs	xch_error		;Disk full
	move.l	d2,d4			;predictor
	move.l	NextFreeCluster(a4),d0
	bsr	ExAllocCluster
	tst.l	d0
	bmi	xch_xfail
	move.l	d0,d2
	moveq.l	#-1,d1
	bsr	PutFATEntryOk		;found cluster = "end of chain"
	tst.l	d0
	beq	xch_scanfail
	move.l	d2,NextFreeCluster(a4)
	move.l	d4,d0
	ble	xch_end			;no predictor
	move.l	d2,d1
	bsr	PutFATEntryOk		;..append there
	tst.l	d0
	beq	xch_readfail
	bra	xch_end
xch_xfail:
	cmp.l	#-2,d0
	bne	xch_error		;volume full
	move.w	#225,ErrorNum(a4)	;bitmap unreadable, nothing changed yet
	bra	xch_scanfail

;--- free cluster chain ------------------------------------
; d0 <- ULONG StartClustersummer;
; d0 -> BOOL success. Earlier freed clusters stay freed on failure.

FreeChain:
	movem.l	d2-d5/a2,-(sp)
	clr.w	SeekCount(a4)
	cmp.w	#-2,FATType(a4)
	seq	d5			;exFAT: bitmap too
	move.l	d0,d2
	bsr	CheckWriteMedia
	bne.s	fch_fail
	cmp.l	#FAT_READ_ERROR,d2
	beq.s	fch_fail
	tst.l	d2
	ble.s	fch_ok

	move.l	FreeClusters(a4),d3
	move.l	NextFreeCluster(a4),d4
fch_loop:
	BADCLUSTER d2,d0,fch_done	;damaged chain, no more of it
	move.l	d2,d0
	bsr	NextClusterOk		;read and..
	cmp.l	#FAT_READ_ERROR,d0
	beq.s	fch_partial
	tst.l	d0
	beq.s	fch_done		;is free already
	exg.l	d0,d2
	move.l	d0,a2			;current cluster, count only after clearing
	moveq.l	#0,d1
	bsr	PutFATEntryOk		;..delete entry
	tst.l	d0
	beq.s	fch_partial
	tst.b	d5
	beq	fch_nobit
	move.l	a2,d0
	bsr	ExBitClear		;..and release in the bitmap
	tst.l	d0
	beq	fch_partial
fch_nobit:
	tst.l	d4
	beq.s	fch_hint
	cmp.l	a2,d4
	bls.s	fch_count
fch_hint:
	move.l	a2,d4
fch_count:
	addq.l	#1,d3
	tst.l	d2
	bgt.s	fch_loop
fch_done:
	move.l	d3,FreeClusters(a4)
	move.l	d4,NextFreeCluster(a4)
fch_ok:
	moveq.l	#TRUE,d0
fch_end:
	movem.l	(sp)+,d2-d5/a2
	rts
fch_partial:
	move.l	d3,FreeClusters(a4)
	move.l	d4,NextFreeCluster(a4)
fch_fail:
	bsr	LatchWriteFault
	moveq.l	#FALSE,d0
	bra.s	fch_end

;*** High Level file access ********************************
;--- open file ---------------------------------------------
; <- struct XLock *base dir, BPTR_BSTR name, LONG mode;
; -> struct FileHandleExtension *xfh or 0;

OpenFile:
	link.w	a5,#0
	movem.l	d2-d3,-(sp)
	moveq.l	#0,d3
	move.l	8(a5),d2		;&XLock
	move.l	16(a5),d1		;mode
	cmp.w	#1026,d1
	beq.s	of_check		;special case ACTION_FH_FROM_LOCK

	moveq.l	#SHARED_LOCK,d0
	sub.w	#1004,d1		;MODE_READWRITE
	beq.s	of_create

	subq.w	#2,d1			;MODE_NEWFILE
	bne.s	of_open			;MODE_OLDFILE or unknown mode

	moveq.l	#EXCLUSIVE_LOCK,d0
of_create:
	and.l	#CREATE_MODE,d0		;create when nonexistant
of_open:
	move.l	d0,-(sp)
	move.l	12(a5),-(sp)
	move.l	d2,-(sp)
	bsr	LocateObj
	add.w	#12,sp
	move.l	d0,d2
	bne.s	of_check

	move.l	NewObject(a4),d2
	bne.s	of_isfile
	bra	of_end			;no XLock
of_check:
	move.l	d2,a0
	moveq.l	#$18,d1
	and.b	XL_MSDE+MSDE_Flags(a0),d1
	beq.s	of_nodir

	move.w	#212,ErrorNum(a4)	;dont "open" dirs, nor overwrite them
	bra	of_close
of_nodir:
	cmp.l	#1006,16(a5)
	bne.s	of_isfile

	cmp.w	#-2,FATType(a4)
	beq	of_xfreeold
	move.l	d2,a0
	bsr	FreeObj			;overwrite old object
	tst.w	d0
	beq.s	of_close

	move.l	d2,a0
	move.b	#$20,XL_MSDE+MSDE_Flags(a0)
	pea	3.w			;set 3 times, keep the name
	move.l	a0,-(sp)
	bsr	TouchXLock
	addq.l	#8,sp
of_isfile:
	moveq.l	#XFH_Sizeof,d0
	move.l	#MEMF_PUBLIC+MEMF_CLEAR,d1
	CALLEXEC AllocMem
	move.l	d0,d3			;&FileHandleExtension
	beq.s	of_nomem

	move.l	d2,a0
	bsr	FirstCluster
	move.l	d3,a1
	move.l	d2,XFH_XLock(a1)
	move.l	d0,XFH_Cluster(a1)
	tst.l	XL_FilePos(a0)
	bne.s	of_2			;if not already done..

	tst.l	XL_FilePosHi(a0)
	bne	of_2

	move.l	d0,XL_FileChain(a0)	;..init append pointer
of_2:
	lea	FileList(a4),a0
	bsr	MyAddHead
of_end:
	move.l	d3,d0
	movem.l	(sp)+,d2-d3
	unlk	a5
	rts

of_nomem:
	move.w	#103,ErrorNum(a4)
of_close:
	cmp.w	#1026,16+2(a5)		;dont free at FH_FROM_LOCK
	beq.s	of_end

	move.l	d2,a1
	bsr	CloseXLock
	bra.s	of_end

of_xfreeold:
	move.l	d2,a0
	tst.b	XL_MSDE+XMSDE_Meta(a0)
	bpl	of_xfree		;read only refuses below
	btst	#0,XL_MSDE+MSDE_Flags(a0)
	beq	of_xfree
	moveq.l	#2,d0
	bsr	ExMayDo			;the w bit of the own entry
	beq	of_xfree
	move.w	#223,ErrorNum(a4)	;file write protected
	bra	of_close
of_xfree:
	bsr	FreeObj			;overwrite old object
	tst.w	d0
	beq	of_close
	move.l	d2,a0
	move.b	#$20,XL_MSDE+MSDE_Flags(a0)
	clr.l	XL_MSDE+XMSDE_Prot(a0)
	clr.l	XL_MSDE+XMSDE_Owner(a0)
	and.b	#$80,XL_MSDE+XMSDE_Meta(a0) ;own entries go, the rest stays
	pea	3.w			;set 3 times, keep the set
	move.l	a0,-(sp)
	bsr	TouchXLock
	addq.l	#8,sp
	bra	of_isfile

;--- close file --------------------------------------------
; <- struct FileHandleExtension *xfh or 0;
; -> BOOL ok or &Global_Vars;

CloseFile:
	movem.l	d2/a2,-(sp)
	move.l	12(sp),a2		;&FileHandleExtension
	move.l	a2,d0
	beq.s	cf_debug		;secret feature!!!

	moveq.l	#0,d0
	move.w	XFH_Changed(a2),d0	;set access or change date..
	move.l	d0,-(sp)
	move.l	XFH_XLock(a2),-(sp)
	bsr	TouchXLock		;..and write dir entry
	addq.l	#8,sp
	moveq.l	#TRUE,d2
	tst.l	d0
	bne.s	cf_written
	tst.w	XFH_Changed(a2)
	beq.s	cf_read			;an access date is not worth an error
	moveq.l	#FALSE,d2
	cmp.w	#218,ErrorNum(a4)
	beq.s	cf_written
	move.w	#225,ErrorNum(a4)	;protecting the volume would drop the
	bra.s	cf_written		;..buffers of all other files
cf_read:
	clr.w	ErrorNum(a4)
cf_written:
	move.l	XFH_XLock(a2),a1
	bsr	CloseXLock
	ifd	RECORDLOCKING
	tst.l	RecordList(a4)
	beq.s	cf_norec
	bsr	FreeFileRecords
cf_norec:
	endif
	move.l	a2,a1
	bsr	MyRemove
	moveq.l	#XFH_Sizeof,d0
	move.l	a2,a1
	CALLEXEC FreeMem
	subq.l	#1,NumLocks(a4)		;1 less Lock
	move.l	d2,d0
cf_end:
	movem.l	(sp)+,d2/a2
	rts

cf_debug:
	move.l	a4,d0
	bra.s	cf_end

	ifd	RECORDLOCKING
;*** Record locks ******************************************
; Only other record locks look at them, reads and writes do not.

;--- held lock of another handle in the way? ---------------
; a3 <- &RecordLock; d0 -> BOOL

RecordConflict:
	movem.l	d2-d3,-(sp)
	move.l	RL_File(a3),a0
	move.l	XFH_XLock(a0),d2
	move.l	RL_Length(a3),d3
	beq.s	rcf_no
	move.l	RecordList(a4),d0
	bra.s	rcf_test
rcf_loop:
	move.l	d0,a0
	tst.l	RL_Packet(a0)
	bne.s	rcf_next		;waits itself
	move.l	RL_File(a0),a1
	cmp.l	RL_File(a3),a1
	beq.s	rcf_next
	cmp.l	XFH_XLock(a1),d2
	bne.s	rcf_next		;another file
	tst.w	RL_Shared(a0)
	beq.s	rcf_range
	tst.w	RL_Shared(a3)
	bne.s	rcf_next
rcf_range:
	move.l	RL_Offset(a3),d1
	sub.l	RL_Offset(a0),d1
	bcs.s	rcf_before
	cmp.l	RL_Length(a0),d1
	bcs.s	rcf_yes			;starts inside the held one
	bra.s	rcf_next
rcf_before:
	tst.l	RL_Length(a0)
	beq.s	rcf_next
	neg.l	d1
	cmp.l	d3,d1
	bcs.s	rcf_yes			;reaches into the held one
rcf_next:
	move.l	RL_Next(a0),d0
rcf_test:
	bne.s	rcf_loop
rcf_no:
	moveq.l	#FALSE,d0
rcf_end:
	movem.l	(sp)+,d2-d3
	rts
rcf_yes:
	moveq.l	#TRUE,d0
	bra.s	rcf_end

;--- append to the list, the oldest is served first --------
; a3 <- &RecordLock

AddRecord:
	lea	RecordList-RL_Next(a4),a0
adr_loop:
	move.l	RL_Next(a0),d0
	beq.s	adr_end
	move.l	d0,a0
	bra.s	adr_loop
adr_end:
	move.l	a3,RL_Next(a0)
	rts

; a3 <- &RecordLock, not in the list

FreeRecord:
	move.l	a3,a1
	moveq.l	#RL_Sizeof,d0
	CALLEXEC FreeMem
	rts

;--- timeout of a waiting packet ---------------------------
; a3 <- &RecordLock

StartRecordTimer:
	move.l	TimeRequest(a4),a0
	move.l	MN_ReplyPort(a0),MN_ReplyPort(a3)
	move.w	#TR_Sizeof,MN_Length(a3)
	move.l	IO_Device(a0),IO_Device(a3)
	move.l	IO_Unit(a0),IO_Unit(a3)
	move.b	#NT_MESSAGE,LN_Type(a3)	;not done yet, for CheckIO
	move.w	#TR_ADDREQUEST,IO_Command(a3)
	move.l	RL_Packet(a3),a0
	move.l	DP_Arg5(a0),d0		;1/50 seconds
	moveq.l	#50,d1
	UDIVMOD32
	move.l	d0,TR_Seconds(a3)
	mulu.w	#20000,d1
	move.l	d1,TR_Micros(a3)
	move.l	a3,a1
	CALLEXEC SendIO
	rts

StopRecordTimer:
	move.l	a3,a1
	CALLEXEC CheckIO
	tst.l	d0
	bne.s	srt_done
	move.l	a3,a1
	CALLEXEC AbortIO
srt_done:
	move.l	a3,a1
	CALLEXEC WaitIO
	rts

;--- reply to a waiting packet -----------------------------
; a3 <- &RecordLock, its timer is done; d0 <- error code or 0 "locked"

AnswerRecord:
	move.l	RL_Packet(a3),a0
	clr.l	RL_Packet(a3)
	move.l	d0,DP_Res2(a0)
	beq.s	anr_ok
	move.w	d0,LastDosError(a4)
anr_ok:
	seq	d0
	ext.w	d0
	ext.l	d0			;TRUE without an error
	move.l	d0,DP_Res1(a0)
	bra	ReplyDosPacket

;--- give waiting packets the records that are free now ----

GrantRecords:
	move.l	a3,-(sp)
	move.l	RecordList(a4),d0
	bra.s	grr_test
grr_loop:
	move.l	d0,a3
	tst.l	RL_Packet(a3)
	beq.s	grr_next
	bsr	RecordConflict
	tst.l	d0
	bne.s	grr_next
	bsr	StopRecordTimer
	moveq.l	#0,d0
	bsr	AnswerRecord
grr_next:
	move.l	RL_Next(a3),d0
grr_test:
	bne.s	grr_loop
	move.l	(sp)+,a3
	rts

;--- refuse the packets that waited long enough ------------

RecordTimeouts:
	movem.l	a2-a3,-(sp)
	lea	RecordList-RL_Next(a4),a2
rto_loop:
	move.l	RL_Next(a2),d0
	beq.s	rto_end
	move.l	d0,a3
	tst.l	RL_Packet(a3)
	beq.s	rto_next
	move.l	a3,a1
	CALLEXEC CheckIO
	tst.l	d0
	beq.s	rto_next
	move.l	a3,a1
	CALLEXEC WaitIO			;off the port
	move.l	RL_Next(a3),RL_Next(a2)
	move.l	#242,d0			;lock timeout
	bsr	AnswerRecord
	bsr	FreeRecord
	bra.s	rto_loop
rto_next:
	move.l	a3,a2
	bra.s	rto_loop
rto_end:
	movem.l	(sp)+,a2-a3
	rts

;--- a handle closes, its record locks go with it ----------
; a2 <- &FileHandleExtension

FreeFileRecords:
	movem.l	d2/a3,-(sp)
	lea	RecordList-RL_Next(a4),a0
	move.l	a0,d2
ffr_loop:
	move.l	d2,a0
	move.l	RL_Next(a0),d0
	beq.s	ffr_end
	move.l	d0,a3
	cmp.l	RL_File(a3),a2
	bne.s	ffr_next
	move.l	RL_Next(a3),RL_Next(a0)
	tst.l	RL_Packet(a3)
	beq.s	ffr_free
	bsr	StopRecordTimer
	move.l	#241,d0			;lock collision
	bsr	AnswerRecord
ffr_free:
	bsr	FreeRecord
	bra.s	ffr_loop
ffr_next:
	move.l	a3,d2
	bra.s	ffr_loop
ffr_end:
	bsr	GrantRecords
	movem.l	(sp)+,d2/a3
	rts
	endif

;--- FH_Arg1 valid? ----------------------------------------
; d0 <- &FileHandleExtension
; d0 -> &FileHandleExtension or 0

CheckXFH:
	tst.l	d0
	beq.s	cxfh_end

	move.l	FileList(a4),d1
cxfh_loop:
	move.l	d1,a0
	move.l	(a0),d1
	beq.s	cxfh_error		;not in List, invalid

	cmp.l	a0,d0
	bne.s	cxfh_loop		;search on
cxfh_end:
	rts

cxfh_error:
	moveq.l	#0,d0
	bra.s	cxfh_end

;--- cluster of a file by its index ------------------------
; The append pointer of the file shortens the way: XL_FileChain is the
; cluster with byte XL_FilePos.
; a0 <- &XLock, d0 <- index
; d0 -> cluster or end marker or 0, or FAT_READ_ERROR (ErrorNum set)
; d1 -> clusters missing in front of the index, if the chain ended

ClusterAt:
	movem.l	d2-d3,-(sp)
	move.l	d0,d2
	cmp.w	#-2,FATType(a4)
	bne.s	cla_chain
	tst.b	XL_MSDE+MSDE_unused1(a0)
	beq.s	cla_chain
	move.l	XL_MSDE+MSDE_FSize(a0),d0 ;contiguous
	move.l	XL_MSDE+XMSDE_SizeHi(a0),d1
	bsr	ExClusters
	sub.l	d0,d2
	bcc.s	cla_ended
	add.l	d0,d2
	bsr	FirstCluster
	add.l	d2,d0
	moveq.l	#0,d2
	bra.s	cla_first
cla_ended:
	moveq.l	#0,d0
	bra.s	cla_end
cla_chain:
	move.l	XL_FilePos(a0),d0
	move.l	XL_FilePosHi(a0),d1
	bsr	ExPos2Idx
	move.l	d0,d3
	move.l	XL_FileChain(a0),d0
	ble.s	cla_begin
	sub.l	d3,d2
	bcc.s	cla_first
	add.l	d3,d2
cla_begin:
	bsr	FirstCluster
cla_first:
	move.l	LastCluster(a4),d3
	bra.s	cla_test
cla_loop:
	bsr	NextCluster
cla_test:
	tst.l	d0
	ble.s	cla_end
	cmp.l	d3,d0
	bhi.s	cla_bad
	subq.l	#1,d2
	bcc.s	cla_loop
cla_end:
	move.l	d2,d1
	movem.l	(sp)+,d2-d3
	rts
cla_bad:
	move.w	#225,ErrorNum(a4)
	moveq.l	#FAT_READ_ERROR,d0
	bra.s	cla_end

;--- cluster of a handle that lost it or stood at the end ---
; a2 <- &FileHandleExtension, XFH_Cluster <= 0
; d0 -> cluster, also in XFH_Cluster, or 0 "file ends here" or
;	-1 (ErrorNum set)

FindCluster:
	move.l	XFH_XLock(a2),a0
	move.l	XFH_CurrentPos(a2),d0
	move.l	XFH_PosHi(a2),d1
	bsr	ExPos2Idx
	bsr	ClusterAt
	tst.l	d0
	bgt.s	fcl_found
	cmp.l	#FAT_READ_ERROR,d0
	beq.s	fcl_fail
	tst.l	d1
	bne.s	fcl_short
	move.l	XFH_CurrentPos(a2),d0
	move.l	ClusterMask(a4),d1
	and.l	d0,d1
	bne.s	fcl_short
	move.l	XFH_XLock(a2),a0
	cmp.l	XL_MSDE+MSDE_FSize(a0),d0
	bne.s	fcl_short
	cmp.w	#-2,FATType(a4)
	bne.s	fcl_ends
	move.l	XFH_PosHi(a2),d0
	cmp.l	XL_MSDE+XMSDE_SizeHi(a0),d0
	bne.s	fcl_short
fcl_ends:
	moveq.l	#0,d0			;the next cluster is not there yet
	rts

fcl_found:
	move.l	d0,XFH_Cluster(a2)
	rts

fcl_short:
	move.w	#219,ErrorNum(a4)	;chain too short for the file length
fcl_fail:
	moveq.l	#-1,d0
	rts

;--- does a chain end within the size of the volume? --------
; d0 <- cluster
; d0 -> the same or FAT_READ_ERROR (ErrorNum set)

ChainEnds:
	movem.l	d2-d3,-(sp)
	move.l	d0,d2
	move.l	LastCluster(a4),d3
che_loop:
	bsr	NextCluster
	cmp.l	#FAT_READ_ERROR,d0
	beq.s	che_end
	tst.l	d0
	ble.s	che_ok
	subq.l	#1,d3
	bne.s	che_loop
	move.w	#225,ErrorNum(a4)
	moveq.l	#FAT_READ_ERROR,d0
	bra.s	che_end
che_ok:
	move.l	d2,d0
che_end:
	movem.l	(sp)+,d2-d3
	rts

;--- append clusters to a file -----------------------------
; Clusters the chain has beyond the size of the file come first.
; a3 <- &XLock, d0 <- clusters of its size, d1 <- clusters to add (> 0)
; d0 -> clusters missing because the disk is full, or -1 (ErrorNum set,
;	no cluster added)
; d1 -> last cluster or 0

GrowChain:
	movem.l	d2-d5,-(sp)
	move.l	d1,d2
	moveq.l	#0,d4
	moveq.l	#0,d5			;first new cluster
	move.l	a3,a0
	subq.l	#1,d0
	bcs.s	gch_empty
	bsr	ClusterAt
	move.l	d0,d4
	bgt.s	gch_old
	cmp.l	#FAT_READ_ERROR,d0
	beq.w	gch_fail
	move.w	#219,ErrorNum(a4)	;chain too short for the file length
	bra.w	gch_fail
gch_empty:
	bsr	FirstCluster
	bra.s	gch_more
gch_old:
	bsr	NextCluster
	cmp.l	#FAT_READ_ERROR,d0
	beq.w	gch_fail
gch_more:
	tst.l	d0
	ble.s	gch_new
	bsr	ChainEnds		;clusters behind the size: not a loop?
	cmp.l	#FAT_READ_ERROR,d0
	beq.w	gch_fail
	bra.s	gch_have
gch_next:
	move.l	d4,d0
	bsr	NextCluster
	cmp.l	#FAT_READ_ERROR,d0
	beq.s	gch_fail
	tst.l	d0
	ble.s	gch_new
gch_have:
	move.l	d0,d4
	subq.l	#1,d2
	bne.s	gch_next
	bra.s	gch_done
gch_new:
	move.l	d4,d0
	bsr	ExtendChain
	tst.l	d0
	bmi.s	gch_full
	tst.l	d5
	bne.s	gch_link
	move.l	d0,d5
	move.l	d4,d3			;the one before it
gch_link:
	tst.l	d4
	bne.s	gch_1
	move.w	d0,XL_MSDE+MSDE_1L(a3)	;the first one of the file
	tst.w	FATType(a4)
	bpl.s	gch_1
	swap	d0
	move.w	d0,XL_MSDE+MSDE_1H(a3)
	swap	d0
gch_1:
	move.l	d0,d4
	subq.l	#1,d2
	bne.s	gch_new
gch_done:
	move.l	d2,d0
	move.l	d4,d1
gch_end:
	movem.l	(sp)+,d2-d5
	rts
gch_full:
	cmp.w	#221,ErrorNum(a4)	;only disk-full permits a partial resize
	beq.s	gch_done
	tst.l	d5
	beq.s	gch_fail
	move.w	ErrorNum(a4),d2
	move.l	d3,d0			;take the new clusters off again
	beq.s	gch_unfirst
	moveq.l	#-1,d1
	bsr	PutFATEntry
	tst.l	d0
	beq.s	gch_fail
	bra.s	gch_unlinked
gch_unfirst:
	clr.w	XL_MSDE+MSDE_1L(a3)
	tst.w	FATType(a4)
	bpl.s	gch_unlinked
	clr.w	XL_MSDE+MSDE_1H(a3)
gch_unlinked:
	move.l	d5,d0
	bsr	FreeChain
	move.w	d2,ErrorNum(a4)
gch_fail:
	moveq.l	#-1,d0
	bra.s	gch_end

;--- seek into file ----------------------------------------
; <- struct FileHandleExtension *xfh, LONG new Position, LONG mode;
; -> LONG old Position or -1;

SeekFilePos:
	cmp.w	#-2,FATType(a4)
	beq	SeekFilePosEx
	movem.l	d2-d5,-(sp)
	move.l	20(sp),a0		  ;&FileHandleExtension
	move.l	XFH_CurrentPos(a0),d2	  ;old Position
	move.l	XFH_XLock(a0),a1	  ;&XLock
	move.l	XL_MSDE+MSDE_FSize(a1),d4 ;file length
	move.l	24(sp),d0
	move.l	28(sp),d1		;mode..
	beq.s	sfp_fromcurrent

	addq.l	#1,d1
	beq.s	sfp_test		;off file beginning

	subq.l	#2,d1
	bne.s	sfp_error		;..invalid

	add.l	d4,d0			;off end of file
	bra.s	sfp_test
sfp_fromcurrent:
	add.l	d2,d0			;off old position
sfp_test:
	cmp.l	d0,d4			;new Position:..
	bcc.s	sfp_seek		;..0 ~ file length permitted
sfp_error:
	move.w	#219,ErrorNum(a4)
sfp_fail:
	moveq.l	#-1,d0
sfp_end:
	movem.l	(sp)+,d2-d5
	rts

sfp_seek:
	moveq.l	#-1,d5			;for UpdateFileChain()
	move.l	d0,d4			;new Position in Bytes..
	move.w	BlockShift(a4),d1
	add.w	ClusterShift(a4),d1
	lsr.l	d1,d0
	move.l	d0,d3			;..and in Clusters
	move.l	d2,d0
	lsr.l	d1,d0
	cmp.l	d0,d3
	beq.s	sfp_found		;already there

	move.l	VolumeNode(a4),d1
	cmp.l	XL_Volume(a1),d1
	beq.s	sfp_mounted		;OK, Disk inserted

	move.w	#218,ErrorNum(a4)	;no,..
	bra.s	sfp_fail		;..FAT unavailable
sfp_mounted:
	move.l	d3,d1
	bsr	SeekChain
	beq.s	sfp_error		;Cluster chain too short for target position
	move.l	d0,d5
	move.l	20(sp),a0
sfp_found:
	move.l	d4,XFH_CurrentPos(a0)
	move.l	d5,d0
	bsr	UpdateFileChain
	move.l	d2,d0			;return old Position
	bra.s	sfp_end

;--- go to a cluster of a file by its index ----------------
; The chain leads forward only. SeekMarks holds clusters of the file last
; sought in, 1 << SeekShift apart, and the walk starts at the nearest one
; or at the cluster of the handle. Only walks from the beginning or from a
; mark set new ones. Freeing any chain drops the marks.
; a0 <- &FileHandleExtension; d0 <- index of XFH_Cluster
; d1 <- index wanted, goes to XFH_Cluster
; d0 -> previous cluster or -1; d1 -> FALSE "chain too short", also in Z

SEEK_MARKS	= 32
SEEK_SHIFT	= 6			;log2 of the first distance

SeekChain:
	movem.l	d2-d7/a0/a2-a3/a5,-(sp)
	move.l	d0,d5
	move.l	d1,d3
	move.l	LastCluster(a4),a5
	subq.l	#2,a5			;for the range check
	sub.l	a3,a3			;no marks
	move.l	XFH_Cluster(a0),d4
	ble.s	skc_begin		;was the end, another handle wrote on
	sub.l	d0,d1
	bcs.s	skc_begin
	moveq.l	#1<<SEEK_SHIFT,d0
	cmp.l	d0,d1
	bls	skc_walk		;a short way
	tst.l	d5
	bne.s	skc_file
skc_begin:
	moveq.l	#0,d4
skc_file:
	move.l	XFH_XLock(a0),a0
	bsr	FirstCluster
	cmp.l	SeekFirst(a4),d0
	bne.s	skc_new
	tst.w	SeekCount(a4)
	bne.s	skc_known
skc_new:
	move.l	d0,SeekFirst(a4)
	clr.w	SeekCount(a4)
	move.w	#SEEK_SHIFT,SeekShift(a4)
skc_known:
	tst.l	d4
	bne.s	skc_from
	move.l	d0,d4			;from the beginning
	moveq.l	#0,d5
	lea	SeekMarks(a4),a3
skc_from:
	move.w	SeekShift(a4),d2
skc_fit:
	move.l	d3,d0
	lsr.l	d2,d0			;marks up to the target
	moveq.l	#SEEK_MARKS,d1
	cmp.l	d1,d0
	bls.s	skc_near

	move.w	SeekCount(a4),d1	;too many: keep every other one
	lsr.w	#1,d1
	move.w	d1,SeekCount(a4)
	lea	SeekMarks(a4),a0
	move.l	a0,a1
	bra.s	skc_pnext
skc_pack:
	addq.l	#4,a1
	move.l	(a1)+,(a0)+
skc_pnext:
	dbf	d1,skc_pack
	addq.w	#1,d2
	bra.s	skc_fit

skc_near:
	move.w	d2,SeekShift(a4)
	moveq.l	#0,d1
	move.w	SeekCount(a4),d1
	cmp.l	d1,d0
	bcc.s	skc_mark
	move.l	d0,d1
skc_mark:
	move.l	d1,d0
	lsl.l	d2,d0			;index of the last mark before the target
	cmp.l	d5,d0
	bls.s	skc_walk		;not nearer
	move.l	d0,d5
	lsl.l	#2,d1
	lea	SeekMarks(a4),a3
	move.l	-4(a3,d1.l),d4
skc_walk:
	lea	NextFATCluster(pc),a2
	cmp.w	#-2,FATType(a4)
	bne.s	skc_go
	lea	NextCluster(pc),a2
skc_go:
	move.l	d4,d0
	moveq.l	#-1,d7

skc_part:				;walk to the next new mark or the target
	move.l	d3,d6
	moveq.l	#0,d4
	move.l	a3,d1
	beq.s	skc_steps		;set no marks
	moveq.l	#0,d1
	move.w	SeekCount(a4),d1
	cmp.w	#SEEK_MARKS,d1
	bcc.s	skc_steps
	addq.l	#1,d1
	lsl.l	d2,d1
	cmp.l	d1,d3
	bcs.s	skc_steps		;behind the target
	cmp.l	d5,d1
	bcs.s	skc_steps		;passed without a mark
	move.l	d1,d6
	moveq.l	#1,d4
skc_steps:
	sub.l	d5,d6
	add.l	d6,d5
	tst.l	d6
	beq.s	skc_there
skc_loop:
	move.l	d0,d7
	subq.l	#2,d0
	cmp.l	a5,d0
	bhi.s	skc_short		;the end or no cluster of the volume
	move.l	d7,d0
	jsr	(a2)
	subq.l	#1,d6
	bne.s	skc_loop
skc_there:
	tst.w	d4
	beq.s	skc_done
	tst.l	d0
	ble.s	skc_ended
	move.w	SeekCount(a4),d1
	addq.w	#1,SeekCount(a4)
	lsl.w	#2,d1
	move.l	d0,(a3,d1.w)
	cmp.l	d3,d5
	bne.s	skc_part
skc_done:
	move.l	24(sp),a0
	move.l	d0,XFH_Cluster(a0)
	move.l	d7,d0
	moveq.l	#TRUE,d1
skc_end:
	movem.l	(sp)+,d2-d7/a0/a2-a3/a5
	rts
skc_ended:
	cmp.l	d3,d5
	beq.s	skc_done		;the end of the file
skc_short:
	moveq.l	#FALSE,d1
	bra.s	skc_end

;--- update append pointer ---------------------------------
; d0 <- previous Cluster #
; a0 <- &FileHandleExtension

UpdateFileChain:
	cmp.w	#-2,FATType(a4)
	beq	UpdateFileChainEx
	move.l	XFH_XLock(a0),a1	;&XLock
	move.l	XL_FilePos(a1),d1
	cmp.l	XFH_CurrentPos(a0),d1
	bcc.s	ufc_end			;would be no improvement

	move.l	XFH_Cluster(a0),d1	;if valid, remember current..
	bgt.s	ufc_ok

	move.l	XFH_CurrentPos(a0),d1
	and.l	ClusterMask(a4),d1
	bne.s	ufc_end
	tst.l	d0			;..or previous cluster otherwise,..
	ble.s	ufc_end
	move.l	d0,XL_FileChain(a1)
	move.l	XFH_CurrentPos(a0),d1
	subq.l	#1,d1			;..which holds the byte before
	move.l	d1,XL_FilePos(a1)
ufc_end:
	rts
ufc_ok:
	move.l	d1,XL_FileChain(a1)
	move.l	XFH_CurrentPos(a0),XL_FilePos(a1)
	rts

;--- seek into an exFAT file with 64-bit positions ---------
; <- struct FileHandleExtension *xfh, LONG offset (signed),
;    LONG mode;
; -> d0.l = old position (low longword), d1.l = high longword or -1
;    on error. Contiguous files are positioned without walking the
;    chain.

SeekFilePosEx:
	move.l	4(sp),a0		;xfh
	move.l	XFH_XLock(a0),a1
	move.l	8(sp),d0		;offset
	move.l	12(sp),d1		;mode
	tst.l	XL_MSDE+XMSDE_SizeHi(a1)
	bne	sfe_big
	tst.l	d1			;below 4 Gbyte the position wraps
	beq	sfe_cur32		;at 32 bits, as on FAT
	cmp.l	#1,d1
	bne	sfe_zext		;OFFSET_BEGINNING or invalid
	add.l	XL_MSDE+MSDE_FSize(a1),d0
	bra	sfe_beg32
sfe_cur32:
	add.l	XFH_CurrentPos(a0),d0
sfe_beg32:
	moveq.l	#-1,d1			;OFFSET_BEGINNING
	bra	sfe_zext
sfe_big:
	cmp.l	#-1,d1
	beq	sfe_zext		;from the beginning: never negative
	sub.l	a1,a1
	tst.l	d0
	bpl	sfe_call
	subq.l	#1,a1			;sign extended
	bra	sfe_call
sfe_zext:
	sub.l	a1,a1
sfe_call:
	move.l	d1,-(sp)		;mode
	move.l	d0,-(sp)		;offset low
	move.l	a1,-(sp)		;offset high
	move.l	12+4(sp),-(sp)		;xfh
	bsr	SeekFilePos64
	add.w	#16,sp
	tst.l	d1
	bpl	sfe_end
	moveq.l	#-1,d0			;error: -1
sfe_end:
	rts

; <- struct FileHandleExtension *xfh, LONG offset high, ULONG offset
;    low, LONG mode;
; -> d0.l/d1.l = old position low/high, d1 = -1 on error

SFE_NEWHI	= -4
SFE_PREV	= -8

SeekFilePos64:
	link.w	a5,#SFE_PREV
	movem.l	d2-d7/a2-a3,-(sp)
	move.l	8(a5),a2		;&FileHandleExtension
	move.l	XFH_XLock(a2),a3	;&XLock
	move.l	VolumeNode(a4),d0
	cmp.l	XL_Volume(a3),d0
	beq	sfe_mounted
	move.w	#218,ErrorNum(a4)	;FAT unavailable
	bra	sfe_fail
sfe_mounted:
	move.l	XFH_CurrentPos(a2),d2	;old position
	move.l	XFH_PosHi(a2),d3
	move.l	16(a5),d4		;offset low
	move.l	12(a5),d5		;offset high
	move.l	20(a5),d1		;mode
	beq	sfe_cur			;OFFSET_CURRENT
	addq.l	#1,d1
	beq	sfe_beg			;OFFSET_BEGINNING
	subq.l	#2,d1
	bne	sfe_error		;invalid mode
	move.l	XL_MSDE+MSDE_FSize(a3),d6
	move.l	XL_MSDE+XMSDE_SizeHi(a3),d7
	bra	sfe_add
sfe_beg:
	moveq.l	#0,d6
	moveq.l	#0,d7
	bra	sfe_add
sfe_cur:
	move.l	d2,d6
	move.l	d3,d7
sfe_add:
	add.l	d6,d4			;new position = base + offset
	addx.l	d7,d5
	bmi	sfe_error		;before the file beginning
	move.l	XL_MSDE+XMSDE_SizeHi(a3),d0
	cmp.l	d0,d5
	bhi	sfe_error		;behind the end
	bcs	sfe_inside
	move.l	XL_MSDE+MSDE_FSize(a3),d0
	cmp.l	d0,d4
	bhi	sfe_error
sfe_inside:

;- - find the cluster - - - - - - - - - - - - - - - - - - -

	moveq.l	#-1,d7			;previous cluster for UpdateFileChain()
	move.l	d4,d0
	move.l	d5,d1
	bsr	ExPos2Idx
	move.l	d0,d6			;index of target cluster
	move.l	d2,d0
	move.l	d3,d1
	bsr	ExPos2Idx		;index of current cluster
	moveq.l	#0,d3
	move.w	XL_MSDE+MSDE_1H(a3),d3
	swap	d3
	move.w	XL_MSDE+MSDE_1L(a3),d3	;first cluster
	tst.b	XL_MSDE+MSDE_unused1(a3)
	bne	sfe_contig

	cmp.l	d0,d6
	beq	sfe_found
	move.l	d6,d1
	move.l	a2,a0
	bsr	SeekChain
	beq	sfe_error		;chain too short for the position
	move.l	d0,d7
	bra	sfe_found

sfe_contig:
	tst.l	d3
	beq	sfe_found		;empty file
	move.l	XL_MSDE+MSDE_FSize(a3),d0
	move.l	XL_MSDE+XMSDE_SizeHi(a3),d1
	bsr	ExClusters
	add.l	d3,d6			;target cluster
	add.l	d3,d0			;behind the run
	cmp.l	d0,d6
	bcs	sfe_cset
	move.l	d0,d7
	subq.l	#1,d7			;previous = last cluster of the run
	moveq.l	#-1,d6			;"end of chain"
sfe_cset:
	move.l	d6,XFH_Cluster(a2)
sfe_found:
	move.l	XFH_CurrentPos(a2),d2	;old position for the result
	move.l	XFH_PosHi(a2),d3
	move.l	d4,XFH_CurrentPos(a2)
	move.l	d5,XFH_PosHi(a2)
	move.l	d7,d0
	move.l	a2,a0
	bsr	UpdateFileChain
	move.l	d2,d0
	move.l	d3,d1
	bra	sfe_done

sfe_error:
	move.w	#219,ErrorNum(a4)
sfe_fail:
	moveq.l	#-1,d1
sfe_done:
	movem.l	(sp)+,d2-d7/a2-a3
	unlk	a5
	rts

;--- update append pointer, 64-bit -------------------------
; d0 <- previous Cluster #
; a0 <- &FileHandleExtension

UpdateFileChainEx:
	move.l	XFH_XLock(a0),a1	;&XLock
	move.l	XL_FilePosHi(a1),d1
	cmp.l	XFH_PosHi(a0),d1
	bhi	ufx_end			;highest seen position is above
	bcs	ufx_better
	move.l	XL_FilePos(a1),d1
	cmp.l	XFH_CurrentPos(a0),d1
	bcc	ufx_end			;would be no improvement
ufx_better:
	move.l	XFH_Cluster(a0),d1	;if valid, remember current..
	bgt	ufx_ok
	move.l	XFH_CurrentPos(a0),d1
	and.l	ClusterMask(a4),d1
	bne	ufx_end
	tst.l	d0			;..or previous cluster otherwise,..
	ble	ufx_end
	move.l	d0,XL_FileChain(a1)
	move.l	XFH_CurrentPos(a0),d0
	move.l	XFH_PosHi(a0),d1
	subq.l	#1,d0			;..which holds the byte before
	bcc	ufx_1
	subq.l	#1,d1
ufx_1:
	move.l	d0,XL_FilePos(a1)
	move.l	d1,XL_FilePosHi(a1)
	rts
ufx_ok:
	move.l	d1,XL_FileChain(a1)
	move.l	XFH_CurrentPos(a0),XL_FilePos(a1)
	move.l	XFH_PosHi(a0),XL_FilePosHi(a1)
ufx_end:
	rts

;--- read file ---------------------------------------------
; <- struct FileHandleExtension *xfh, BYTE *target, LONG length;
; -> LONG read length;

RFF_RESULT	= -4
;-6.w unused
RFF_MODE	= -8
RFF_FSIZE	= -12

ReadFromFile:
	link.w	a5,#RFF_FSIZE
	movem.l	d2-d6/a2-a3,-(sp)
	move.l	8(a5),a2		;&FileHandleExtension
	move.l	12(a5),a3		;&target
	move.l	16(a5),d4		;length
	move.l	VolumeNode(a4),d1
	move.l	XFH_XLock(a2),a0
	bsr	ExRestLength
	add.l	XFH_CurrentPos(a2),d0	;pseudo end position, 32-bit modulo
	move.l	d0,RFF_FSIZE(a5)
	move.l	XFH_XLock(a2),a0
	move.l	VolumeNode(a4),d1
	cmp.l	XL_Volume(a0),d1
	beq.s	rff_start		;OK, Disk inserted

	move.w	#218,ErrorNum(a4)	;or not
	moveq.l	#-1,d0
rff_end:
	cmp.w	#-2,FATType(a4)
	beq	rff_exend
rff_return:
	movem.l	(sp)+,d2-d6/a2-a3
	unlk	a5
	rts
rff_exend:
	tst.l	d0
	ble	rff_return
	bsr	ExReadTail		;zeros beyond the valid data
	bra	rff_return

rff_ready:
	move.l	d6,d0
	move.l	a2,a0
	bsr	UpdateFileChain
	move.l	RFF_RESULT(a5),d0
	bra.s	rff_end

rff_badlink:
	move.w	#225,ErrorNum(a4)
	bra.s	rff_error
rff_seekerr:
	move.w	#219,ErrorNum(a4)
rff_error:
	clr.l	XFH_Cluster(a2)		;is ahead of the position: look it up
	move.l	RFF_RESULT(a5),d0
	sub.l	d4,d0
	bne.s	rff_end			;partial success

	moveq.l	#-1,d0			;total failure
	bra.s	rff_end

rff_start:
	moveq.l	#-1,d6			;for UpdateFileChain()
	bsr	ExRestLength
	move.l	XFH_CurrentPos(a2),d5
	and.l	ClusterMask(a4),d5	;Offset from Cluster begin
	cmp.l	d4,d0
	bcc.s	rff_1

	move.l	d0,d4			;limit length to end of file
rff_1:
	move.l	d4,RFF_RESULT(a5)
	beq.s	rff_ready		;nothing to do

	tst.l	XFH_Cluster(a2)
	bgt.s	rff_known
	bsr	FindCluster		;another handle has written on
	tst.l	d0
	bmi.s	rff_error
rff_known:
	move.l	a3,d0
	move.l	d5,d1
	bsr	CheckDirect
	move.w	d0,RFF_MODE(a5)

;- - find a swath of consecutive clusters  - - - - - - - - -

rff_swath:
	move.l	XFH_Cluster(a2),d2
	ble.s	rff_seekerr		;Cluster chain too short for file length
	BADCLUSTER d2,d0,rff_badlink

	move.l	d2,-(sp)		;save d2
	move.l	ClusterSize(a4),d3
	sub.l	d5,d3			;length to Cluster end
	bra.s	rff_snext
rff_scluster:
	move.l	d2,d6
	move.l	d2,d0
	bsr	NextClusterOk
	exg.l	d0,d2
	addq.l	#1,d0
	cmp.l	d0,d2
	bne.s	rff_sblock		;Cluster chain discontinuity
	cmp.l	LastCluster(a4),d2
	bhi.s	rff_sblock

	add.l	ClusterSize(a4),d3	;1 more Cluster in swath
rff_snext:
	cmp.l	d3,d4
	bcc.s	rff_scluster

	move.l	d4,d3			;limit to target length
rff_sblock:
	move.l	d2,XFH_Cluster(a2)	;next swath from here
	move.l	(sp)+,d2		;restore d2 ;-)

;- - read swath  - - - - - - - - - - - - - - - - - - - - - -

	tst.l	d5			;if incomplete,..
	bne.s	rff_buffered		;..buffer 1. Cluster
rff_spart:
	move.l	d2,d0
	move.l	d3,d1
	bsr	BufScan
	move.l	d1,d5			;# direct transfer blocks
	bne.s	rff_direct

rff_buffered:
	move.l	d2,d0
	bsr	Cluster2Block
	moveq.l	#RB_FILEREAD,d1
	move.l	RFF_FSIZE(a5),a0
	add.l	d5,a0
	sub.l	XFH_CurrentPos(a2),a0	;Bytes from Cluster begin to end of file
	bsr	ReadBlocks
	tst.l	d0
	beq.w	rff_error		;read error

	move.l	d0,a0
	add.l	d5,a0			;&source
	move.l	a3,a1			;&target
	sub.l	d5,d1
	move.l	d3,d0			;limit part to..
	cmp.l	d0,d1
	bcc.s	rff_bcopy

	move.l	d1,d0			;..buffer size
rff_bcopy:
	sub.l	d0,d3			;mark progress
	sub.l	d0,d4
	add.l	d0,XFH_CurrentPos(a2)
	bcc	rff_bnc
	addq.l	#1,XFH_PosHi(a2)
rff_bnc:
	add.l	d0,a3
	CALLEXEC CopyMem		;get partial cluster
	addq.l	#1,d2			;next Cluster
	moveq.l	#0,d5			;no more offset
	tst.l	d3
	bne.s	rff_spart		;resume same swath,..

	tst.l	d4
	bne.w	rff_swath		;..or find next one
	bra.w	rff_ready		;all done!!

rff_direct:
	tst.w	RFF_MODE(a5)
	bpl.s	rff_emulate

	move.l	a3,a1			;target
	bsr	_Read
rff_ereturn:
	cmp.l	d0,d5
	bne.w	rff_error		;read error

	move.w	BlockShift(a4),d1
	move.l	d5,d0
	lsl.l	d1,d0			;progress in bytes..
	sub.l	d0,d3
	sub.l	d0,d4
	add.l	d0,XFH_CurrentPos(a2)
	bcc	rff_dnc
	addq.l	#1,XFH_PosHi(a2)
rff_dnc:
	add.l	d0,a3
	move.w	ClusterShift(a4),d1
	move.l	d5,d0
	lsr.l	d1,d0			;..and in Clusters
	add.l	d0,d2
	moveq.l	#0,d5			;no more offset
	tst.l	d3
	bne.w	rff_spart		;resume same swath,..

	tst.l	d4
	bne.w	rff_swath		;..or find next one
	bra.w	rff_ready		;all done!!

rff_emulate:
	movem.l	d2-d4/a2-a3,-(sp)
	move.l	d0,d2			;absolute Block #
	move.l	d1,d3			;# blocks
	moveq.l	#0,d4
	move.l	ClusterBlocks(a4),d4
	bsr	BounceBuffer
	tst.l	d0
	beq.s	rff_eend

	move.l	d0,a2
rff_eloop:
	move.l	d2,d0
	move.l	d4,d1
	move.l	a2,a1
	bsr	_Read
	cmp.l	d0,d4
	bne.s	rff_eend		;read error

	move.l	a2,a0
	move.l	a3,a1
	move.l	ClusterSize(a4),d0
	add.l	d0,a3
	CALLEXEC CopyMem
	add.l	d4,d2
	sub.l	d4,d3
	bgt.s	rff_eloop
rff_eend:
	move.l	d5,d0
	sub.l	d3,d0
	movem.l	(sp)+,d2-d4/a2-a3
	bra.w	rff_ereturn

;--- exFAT: data at or beyond the valid data length reads as zeros ---
; a2 <- &FileHandleExtension, positioned behind the data
; a3 <- end of the data in the caller's buffer
; d0 <- bytes read (> 0), kept

ExReadTail:
	movem.l	d0/d2-d3,-(sp)
	move.l	XFH_XLock(a2),a0
	move.l	XFH_CurrentPos(a2),d1
	move.l	XFH_PosHi(a2),d2
	move.l	XL_MSDE+XMSDE_VDLHi(a0),d3
	sub.l	XL_MSDE+XMSDE_VDL(a0),d1
	subx.l	d3,d2			;end - valid data length
	bmi	ert_end			;all valid
	tst.l	d2
	bne	ert_zero		;all beyond
	cmp.l	d0,d1
	bcc	ert_zero
	move.l	d1,d0			;the part beyond
	beq	ert_end
ert_zero:
	move.l	a3,a1
	move.l	a1,d1
	btst	#0,d1
	beq	ert_even
	clr.b	-(a1)
	subq.l	#1,d0
ert_even:
	move.l	d0,d1
	lsr.l	#2,d1
	beq	ert_bytes
ert_long:
	clr.l	-(a1)
	subq.l	#1,d1
	bne	ert_long
ert_bytes:
	and.w	#3,d0
	beq	ert_end
ert_byte:
	clr.b	-(a1)
	subq.w	#1,d0
	bne	ert_byte
ert_end:
	movem.l	(sp)+,d0/d2-d3
	rts

;--- test direct transfer support --------------------------
; d0 <- &RAM
; d1 <- Byte offset off Cluster begin
; d0 -> BOOL ok

CheckDirect:
	tst.l	d1
	beq.s	chd_1

	add.l	ClusterSize(a4),d0
	sub.l	d1,d0
chd_1:
	move.l	EnvecBuf+DE_Mask(a4),d1
	not.l	d1
	and.l	d0,d1			;alignment and..
	bne.s	chd_no

	move.l	d0,a1
	CALLEXEC TypeOfMem
	move.l	BufMemType(a4),d1
	and.l	d1,d0
	cmp.l	d0,d1			;..memory type suitable
	bne.s	chd_no

	moveq.l	#-1,d0
chd_end:
	rts

chd_no:
	moveq.l	#0,d0
	bra.s	chd_end

;--- find suitable range for direct transfer ---------------
; d0 <- Start Cluster #
; d1 <- length in bytes
; d0 -> absolute Start Block #
; d1 -> permitted length in blocks or 0

BufScan:
	movem.l	d2-d3,-(sp)
	move.l	d1,d3
	bsr	Cluster2Block
	add.l	FirstBlock(a4),d0	;abs. Block #
	move.l	d3,d1
	move.w	ClusterShift(a4),d3
	add.w	BlockShift(a4),d3
	lsr.l	d3,d1
	beq.s	bs_end			;no whole Cluster

	move.w	ClusterShift(a4),d3
	lsl.l	d3,d1			;length in blocks
	move.l	BufList(a4),d2
	bra.s	bs_next
bs_loop:
	move.l	BB_BlockNum(a0),d3
	sub.l	d0,d3
	bcs.s	bs_next			;is before or..

	cmp.l	d1,d3
	bcc.s	bs_next			;..after desired area

	move.l	d3,d1			;limit length
	beq.s	bs_move			;exact hit
bs_next:
	move.l	d2,a0
	move.l	(a0),d2
	bne.s	bs_loop
bs_end:
	movem.l	(sp)+,d2-d3
	rts

bs_move:
	move.l	d0,d3
	move.l	a0,d2
	cmp.l	BufList(a4),d2
	beq.s	bs_end			;optimize:..

	move.l	d2,a1
	bsr	MyRemove
	lea	BufList(a4),a0
	move.l	d2,a1
	bsr	MyAddHead		;..Puffer to start of list
	move.l	d3,d0
	moveq.l	#0,d1
	bra.s	bs_end

;--- write file --------------------------------------------
; <- struct FileHandleExtension *xfh, BYTE *data, LONG length;
; -> LONG written length;

WTF_CLUSTER	= -4
WTF_POS		= -8
;-10.w unused
WTF_MODE	= -12
WTF_FSIZE	= -16
WTF_POSHI	= -20			;position, high longword
WTF_SIZEHI	= -24			;file size after the write
WTF_SIZELO	= -28
WTF_FRAME	= -28

WriteToFile:
	link.w	a5,#WTF_FRAME
	movem.l	d2-d7/a2-a3,-(sp)
	move.l	8(a5),a2		;&FileHandleExtension
	move.l	12(a5),a3		;&source
	move.l	16(a5),d4		;length
	beq.s	wtf_end			;nothing to do

	move.l	XFH_XLock(a2),a0
	move.l	XL_MSDE+MSDE_FSize(a0),WTF_FSIZE(a5)
	move.l	VolumeNode(a4),d1
	cmp.l	XL_Volume(a0),d1
	beq.s	wtf_1			;Disk inserted

	move.w	#218,ErrorNum(a4)	;or not
	bra.s	wtf_end
wtf_1:
	moveq.l	#ID_VALIDATED,d0
	cmp.l	DiskState(a4),d0
	beq.s	wtf_2

	move.w	#214,ErrorNum(a4)	;Disk or..
	bra.s	wtf_end
wtf_2:
	btst	#0,XL_MSDE+MSDE_Flags(a0)
	beq.s	wtf_start
	moveq.l	#2,d0
	bsr	ExMayDo			;exFAT: the w bit of the own entry
	beq	wtf_start

	move.w	#223,ErrorNum(a4)	;..file is read only
wtf_end:
	move.l	16(a5),d0
	sub.l	d4,d0
	movem.l	(sp)+,d2-d7/a2-a3
	unlk	a5
	rts

wtf_start:
	cmp.w	#-2,FATType(a4)
	bne	wtf_start32
	bsr	ExFillGap		;zeros up to the write position
	tst.l	d0
	beq	wtf_end
	move.l	XFH_XLock(a2),a0
	move.l	XL_FileChain(a0),d7
	move.l	XFH_CurrentPos(a2),d5
	move.l	d5,WTF_POS(a5)
	bsr	ExWtfStart
	bra	wtf_3
wtf_start32:
	move.l	XL_FileChain(a0),d7
	move.l	XFH_CurrentPos(a2),d5
	move.l	d5,WTF_POS(a5)
	move.l	d5,d0
	add.l	d4,d0			;new Position
	bcc.s	wtf_fits
	move.w	#221,ErrorNum(a4)	;a file ends at 4 GBytes - 1
	moveq.l	#-1,d0
	move.l	d0,d4
	sub.l	d5,d4
	move.l	d4,16(a5)
	beq	wtf_end
wtf_fits:
	cmp.l	WTF_FSIZE(a5),d0
	bcs.s	wtf_3

	move.l	d0,WTF_FSIZE(a5)	;new file length for ReadBlocks()
wtf_3:
	and.l	ClusterMask(a4),d5	;Offset from Cluster begin
	move.l	XFH_Cluster(a2),d2
	bgt.s	wtf_firstc		;resume last Cluster..

	bsr	FindCluster
	move.l	d0,d2
	bgt.s	wtf_firstc		;another handle has written on
	bmi.s	wtf_end

	move.l	d7,d0
	bgt.s	wtf_extend
	move.l	XFH_XLock(a2),a0
	bsr	FirstCluster
	move.l	d0,d7
wtf_extend:
	bsr	ExtendChain
	tst.l	d0
	bmi.w	wtf_ready		;Disk full

	move.l	d7,d1
	move.l	d0,d7
	move.l	d0,d2			;..or start a new one
	tst.l	d1
	bne.s	wtf_firstc

	move.l	XFH_XLock(a2),a0
	move.w	d0,XL_MSDE+MSDE_1L(a0)	;this is the first..
	tst.w	FATType(a4)
	bpl.s	wtf_firstc

	swap	d0
	move.w	d0,XL_MSDE+MSDE_1H(a0)	;..Cluster of this file
wtf_firstc:
	move.l	d2,WTF_CLUSTER(a5)
	move.l	a3,d0
	move.l	d5,d1
	bsr	CheckDirect
	move.w	d0,WTF_MODE(a5)

;- - find a swath of consecutive clusters  - - - - - - - - -

wtf_swath:
	move.l	WTF_CLUSTER(a5),d2
	bmi.w	wtf_ready		;Disk full
	BADCLUSTER d2,d0,wtf_badlink

	tst.l	d5
	beq.s	wtf_whole
	move.l	d2,d0			;read before the chain grows
	bsr	Cluster2Block
	moveq.l	#RB_FILEREAD,d1
	move.l	WTF_FSIZE(a5),a0
	add.l	d5,a0
	sub.l	WTF_POS(a5),a0
	bsr	ReadBlocks
	tst.l	d0
	beq.w	wtf_ready		;read error
wtf_whole:
	move.l	d2,d6			;save d2
	move.l	ClusterSize(a4),d3
	sub.l	d5,d3			;length to end of Cluster
	bra.s	wtf_snext
wtf_scluster:
	move.l	d2,d7
	move.l	d2,d0
	bsr	NextClusterOk		;next cluster is..
	tst.l	d0
	bgt.s	wtf_s1			;..already present,..

	cmp.l	d3,d4
	beq.s	wtf_s1			;..not needed..

	move.l	d2,d0			;fill up disk, then stop
	bsr	ExtendChain		;..or new
wtf_s1:
	exg.l	d0,d2
	addq.l	#1,d0
	cmp.l	d0,d2
	bne.s	wtf_sblock		;chain discontinuity
	cmp.l	LastCluster(a4),d2
	bhi.s	wtf_sblock

	add.l	ClusterSize(a4),d3	;one more Cluster in this swath
wtf_snext:
	cmp.l	d3,d4
	bcc.s	wtf_scluster

	move.l	d4,d3			;limit to target length
wtf_sblock:
	move.l	d2,WTF_CLUSTER(a5)	;next swath from here
	move.l	d6,d2			;restore d2 ;-)

;- - write swath  - - - - - - - - - - - - - - - - - - - - -

	tst.l	d5			;when incomplete,..
	bne.s	wtf_bufread		;..buffer first Cluster
wtf_spart:
	move.l	d2,d0
	move.l	d3,d1
	bsr	BufScan
	move.l	d1,d5			;# blocks for direct transfer
	bne	wtf_direct

wtf_bufauto:
	moveq.l	#RB_FILENEW,d6
	cmp.w	#-2,FATType(a4)
	bne	wtf_ba32
	bsr	ExWtfEnlarging
	tst.l	d0
	bne	wtf_buffered
	bra	wtf_bufread
wtf_ba32:
	move.l	WTF_POS(a5),d0
	add.l	d4,d0			;when enlarging a file,..
	move.l	XFH_XLock(a2),a0
	cmp.l	XL_MSDE+MSDE_FSize(a0),d0
	bcc.s	wtf_buffered		;..dont preread last Cluster
wtf_bufread:
	moveq.l	#RB_FILEREAD,d6
wtf_buffered:
	move.l	d2,d0
	bsr	Cluster2Block
	move.l	d6,d1
	move.l	WTF_FSIZE(a5),a0
	add.l	d5,a0
	sub.l	WTF_POS(a5),a0		;Bytes from Cluster begin to end of file
	bsr	ReadBlocks
	tst.l	d0
	beq.w	wtf_ready		;read error

	move.l	d0,a1
	add.l	d5,a1			;&target
	sub.l	d5,d1
	move.l	d3,d0			;limit part length..
	cmp.l	d0,d1
	bcc.s	wtf_bcopy

	move.l	d1,d0			;..to end of buffer
wtf_bcopy:
	bsr	SetDirty		;changed blocks
	move.l	a3,a0			;&source
	sub.l	d0,d3			;mark progress
	sub.l	d0,d4
	add.l	d0,WTF_POS(a5)
	bcc	wtf_bnc
	addq.l	#1,WTF_POSHI(a5)
wtf_bnc:
	add.l	d0,a3
	CALLEXEC CopyMem		;put part
	addq.l	#1,d2			;next Cluster
	moveq.l	#0,d5			;no more offset
	tst.l	d3
	bne	wtf_spart		;resume same swath,..

	tst.l	d4
	bne.w	wtf_swath		;..or find next one
	bra.w	wtf_ready		;all done!!

wtf_direct:
	tst.w	WTF_MODE(a5)
	bpl.s	wtf_emulate

	move.l	a3,a0			;source
	bsr	_Write
wtf_ereturn:
	cmp.l	d0,d5
	bne	wtf_ready		;write error

	move.w	BlockShift(a4),d1
	move.l	d5,d0
	lsl.l	d1,d0			;progress in bytes..
	sub.l	d0,d3
	sub.l	d0,d4
	add.l	d0,WTF_POS(a5)
	bcc	wtf_dnc
	addq.l	#1,WTF_POSHI(a5)
wtf_dnc:
	add.l	d0,a3
	move.w	ClusterShift(a4),d1
	move.l	d5,d0
	lsr.l	d1,d0			;..and in Clusters
	add.l	d0,d2
	moveq.l	#0,d5			;no more offset
	tst.l	d3
	bne.w	wtf_spart		;resume same swath,..

	tst.l	d4
	bne.w	wtf_swath		;..or find next one
	bra.s	wtf_ready		;all done!!!

wtf_emulate:
	movem.l	d2-d4/a2-a3,-(sp)
	move.l	d0,d2			;absolute Block #
	move.l	d1,d3			;# blocks
	moveq.l	#0,d4
	move.l	ClusterBlocks(a4),d4
	bsr	BounceBuffer
	tst.l	d0
	beq.s	wtf_eend

	move.l	d0,a2
wtf_eloop:
	move.l	a3,a0
	move.l	a2,a1
	move.l	ClusterSize(a4),d0
	add.l	d0,a3
	CALLEXEC CopyMem
	move.l	d2,d0
	move.l	d4,d1
	move.l	a2,a0
	bsr	_Write
	cmp.l	d0,d4
	bne.s	wtf_eend		;write error

	add.l	d4,d2
	sub.l	d4,d3
	bgt.s	wtf_eloop
wtf_eend:
	move.l	d5,d0
	sub.l	d3,d0
	movem.l	(sp)+,d2-d4/a2-a3
	bra	wtf_ereturn

;- - summary - - - - - - - - - - - - - - - - - - - - - - - -

wtf_badlink:
	move.w	#225,ErrorNum(a4)	;damaged chain
wtf_ready:				;all done!!!
	move.w	#1,XFH_Changed(a2)	;"file changed"
	move.l	XFH_XLock(a2),a0
	move.l	WTF_POS(a5),d1
	cmp.w	#-2,FATType(a4)
	bne	wtf_r32
	move.l	WTF_POSHI(a5),d2
	cmp.l	XL_MSDE+XMSDE_VDLHi(a0),d2
	bcs	wtf_rx_pos		;below the valid data length
	bhi	wtf_rx_vdl
	cmp.l	XL_MSDE+XMSDE_VDL(a0),d1
	bcs	wtf_rx_pos
wtf_rx_vdl:
	move.l	d1,XL_MSDE+XMSDE_VDL(a0) ;valid data grows
	move.l	d2,XL_MSDE+XMSDE_VDLHi(a0)
	move.l	XL_Parent(a0),a1
	or.w	#$8000,XL_Flags(a1)
	cmp.l	XL_MSDE+XMSDE_SizeHi(a0),d2
	bcs	wtf_rx_pos		;below the size
	bhi	wtf_rx_size
	cmp.l	XL_MSDE+MSDE_FSize(a0),d1
	bcs	wtf_rx_pos
wtf_rx_size:
	move.l	d1,XL_MSDE+MSDE_FSize(a0) ;file has been enlarged
	move.l	d2,XL_MSDE+XMSDE_SizeHi(a0)
wtf_rx_pos:
	move.l	d1,XFH_CurrentPos(a2)
	move.l	d2,XFH_PosHi(a2)
	bra	wtf_r1b
wtf_r32:
	cmp.l	XL_MSDE+MSDE_FSize(a0),d1
	bcs.s	wtf_r1

	move.l	d1,XL_MSDE+MSDE_FSize(a0) ;file has been enlarged
	move.l	XL_Parent(a0),a1
	or.w	#$8000,XL_Flags(a1)
wtf_r1:
	move.l	d1,XFH_CurrentPos(a2)	;always advance position by bytes written
wtf_r1b:
	tst.l	d4
	bne.s	wtf_rwalk		;partial write: recompute current cluster
	move.l	WTF_CLUSTER(a5),XFH_Cluster(a2)
	bra.s	wtf_r2

;	on a short write WTF_CLUSTER may be the "next swath" pointer or even
;	-1 (disk full), so it can't be used as the current-position cluster.
wtf_rwalk:
	clr.l	XFH_Cluster(a2)
	bsr	FindCluster
	tst.l	XFH_Cluster(a2)
	bgt.s	wtf_r2
	moveq.l	#-1,d7			;no cluster for UpdateFileChain
	tst.l	d0
	bne.s	wtf_r2			;error
	move.l	XFH_CurrentPos(a2),d0
	move.l	XFH_PosHi(a2),d1
	subq.l	#1,d0
	bcc.s	wtf_rlast
	subq.l	#1,d1
	bcs.s	wtf_r2			;still empty
wtf_rlast:
	bsr	ExPos2Idx
	move.l	XFH_XLock(a2),a0
	bsr	ClusterAt
	move.l	d0,d7			;last cluster of the file
wtf_r2:
	move.l	d7,d0
	move.l	a2,a0
	bsr	UpdateFileChain
	bra.w	wtf_end

;--- WriteToFile, exFAT: 64-bit position and size ----------
; a2 <- &FileHandleExtension, d4 <- length, a5 <- WriteToFile frame;
; sets WTF_POSHI, the size after the write in WTF_SIZEHI/LO and
; WTF_FSIZE for ReadBlocks (end of file as a position near the current
; one, modulo 2^32). Preserves d5 and d7.

ExWtfStart:
	movem.l	d2-d3,-(sp)
	move.l	XFH_XLock(a2),a0
	move.l	XFH_PosHi(a2),WTF_POSHI(a5)
	move.l	XFH_CurrentPos(a2),d0
	move.l	XFH_PosHi(a2),d1
	add.l	d4,d0
	bcc	wsx_1
	addq.l	#1,d1			;end of the write
wsx_1:
	move.l	XL_MSDE+MSDE_FSize(a0),d2
	move.l	XL_MSDE+XMSDE_SizeHi(a0),d3
	cmp.l	d3,d1
	bhi	wsx_grow
	bcs	wsx_keep
	cmp.l	d2,d0
	bls	wsx_keep
wsx_grow:
	move.l	d0,d2
	move.l	d1,d3			;the file grows
wsx_keep:
	move.l	d2,WTF_SIZELO(a5)
	move.l	d3,WTF_SIZEHI(a5)
	move.l	d2,d0
	move.l	d3,d1
	sub.l	XFH_CurrentPos(a2),d0
	move.l	XFH_PosHi(a2),d2
	subx.l	d2,d1			;size - position
	bne	wsx_big
	tst.l	d0
	bpl	wsx_pseudo
wsx_big:
	move.l	#$7fffffff,d0
wsx_pseudo:
	add.l	XFH_CurrentPos(a2),d0
	move.l	d0,WTF_FSIZE(a5)
	movem.l	(sp)+,d2-d3
	rts

;--- exFAT: zeros from the valid data length up to the position ----
; a2 <- &FileHandleExtension; d0 -> FALSE on failure (ErrorNum set).
; The handle keeps its position; a failure restores handle and lock.

EFG_CHUNK	= 65536
EFG_POS		= -4			;saved handle and lock state
EFG_POSHI	= -8
EFG_CLUSTER	= -12
EFG_FILEPOS	= -16
EFG_FILEPOSHI	= -20
EFG_FILECHAIN	= -24
EFG_VDL		= -28
EFG_VDLHI	= -32

ExFillGap:
	move.l	XFH_XLock(a2),a0
	move.l	XFH_PosHi(a2),d0
	cmp.l	XL_MSDE+XMSDE_VDLHi(a0),d0
	bhi	efg_gap
	bcs	efg_none		;inside the valid data
	move.l	XFH_CurrentPos(a2),d0
	cmp.l	XL_MSDE+XMSDE_VDL(a0),d0
	bhi	efg_gap
efg_none:
	moveq.l	#TRUE,d0
	rts
efg_gap:
	link.w	a5,#EFG_VDLHI
	movem.l	d2-d5/a3,-(sp)
	move.l	XFH_CurrentPos(a2),d2
	move.l	XFH_PosHi(a2),d3
	move.l	XL_MSDE+XMSDE_VDLHi(a0),d0
	sub.l	XL_MSDE+XMSDE_VDL(a0),d2
	subx.l	d0,d3			;gap = position - valid data length
	move.l	XFH_CurrentPos(a2),EFG_POS(a5)
	move.l	XFH_PosHi(a2),EFG_POSHI(a5)
	move.l	XFH_Cluster(a2),EFG_CLUSTER(a5)
	move.l	XL_FilePos(a0),EFG_FILEPOS(a5)
	move.l	XL_FilePosHi(a0),EFG_FILEPOSHI(a5)
	move.l	XL_FileChain(a0),EFG_FILECHAIN(a5)
	move.l	XL_MSDE+XMSDE_VDL(a0),EFG_VDL(a5)
	move.l	XL_MSDE+XMSDE_VDLHi(a0),EFG_VDLHI(a5)
	move.l	#EFG_CHUNK,d4
efg_alloc:
	move.l	d4,d0
	move.l	BufMemType(a4),d1
	or.l	#MEMF_CLEAR,d1
	CALLEXEC AllocMem
	move.l	d0,a3
	tst.l	d0
	bne	efg_seek
	lsr.l	#1,d4			;try a smaller buffer
	cmp.l	#512,d4
	bcc	efg_alloc
	move.w	#103,ErrorNum(a4)
	bra	efg_fail
efg_seek:
	move.l	XFH_XLock(a2),a0
	pea	-1.w			;OFFSET_BEGINNING
	move.l	XL_MSDE+XMSDE_VDL(a0),-(sp)
	move.l	XL_MSDE+XMSDE_VDLHi(a0),-(sp)
	move.l	a2,-(sp)
	bsr	SeekFilePos64		;to the valid data length
	add.w	#16,sp
	tst.l	d1
	bmi	efg_back
efg_loop:
	move.l	d4,d5
	tst.l	d3
	bne	efg_write
	cmp.l	d2,d5
	bls	efg_write
	move.l	d2,d5			;last part
efg_write:
	move.l	d5,-(sp)
	move.l	a3,-(sp)
	move.l	a2,-(sp)
	bsr	WriteToFile
	add.w	#12,sp
	cmp.l	d0,d5
	bne	efg_back		;write error
	moveq.l	#0,d0
	sub.l	d5,d2
	subx.l	d0,d3
	move.l	d2,d0
	or.l	d3,d0
	bne	efg_loop
	moveq.l	#TRUE,d5
	bra	efg_free
efg_back:
	move.l	XFH_XLock(a2),a0	;restore the saved state, no I/O
	move.l	EFG_POS(a5),XFH_CurrentPos(a2)
	move.l	EFG_POSHI(a5),XFH_PosHi(a2)
	move.l	EFG_CLUSTER(a5),XFH_Cluster(a2)
	move.l	EFG_FILEPOS(a5),XL_FilePos(a0)
	move.l	EFG_FILEPOSHI(a5),XL_FilePosHi(a0)
	move.l	EFG_FILECHAIN(a5),XL_FileChain(a0)
	move.l	EFG_VDL(a5),XL_MSDE+XMSDE_VDL(a0)
	move.l	EFG_VDLHI(a5),XL_MSDE+XMSDE_VDLHi(a0)
	moveq.l	#FALSE,d5
efg_free:
	move.l	a3,a1
	move.l	d4,d0
	CALLEXEC FreeMem
	move.l	d5,d0
	bra	efg_end
efg_fail:
	moveq.l	#FALSE,d0
efg_end:
	movem.l	(sp)+,d2-d5/a3
	unlk	a5
	rts

; d0 -> -1 if the rest of the write reaches or passes the end of the file

ExWtfEnlarging:
	move.l	WTF_POS(a5),d0
	move.l	WTF_POSHI(a5),d1
	add.l	d4,d0
	bcc	wen_1
	addq.l	#1,d1
wen_1:
	move.l	XFH_XLock(a2),a0
	cmp.l	XL_MSDE+XMSDE_SizeHi(a0),d1
	bhi	wen_yes
	bcs	wen_no
	cmp.l	XL_MSDE+MSDE_FSize(a0),d0
	bcc	wen_yes
wen_no:
	moveq.l	#0,d0
	rts
wen_yes:
	moveq.l	#-1,d0
	rts

;--- alter file length -------------------------------------
; <- struct FileHandleExtension *xfh, LONG new length, LONG mode;
; -> LONG new length or -1;

SetFileSize:
	cmp.w	#-2,FATType(a4)
	beq	SetFileSizeLegacy
	movem.l	d2-d5/a2-a3,-(sp)
	move.l	28(sp),a2		;&FileHandleExtension
	move.l	XFH_XLock(a2),a3	;&XLock

;- - prerequisites  - - - - - - - - - - - - - - - - - - - -

	move.l	XL_Volume(a3),d0
	cmp.l	VolumeNode(a4),d0
	bne.w	sfs_notmounted		;FAT unavailable

	moveq.l	#ID_VALIDATED,d0
	cmp.l	DiskState(a4),d0
	bne.w	sfs_diskprot		;Disk or..

	btst	#0,XL_MSDE+MSDE_Flags(a3)
	bne.w	sfs_fileprot		;..file read only
sfs_rwok:

	move.l	FileList(a4),d2
	moveq.l	#0,d1
	bra.s	sfs_snext
sfs_scan:
	cmp.l	XFH_XLock(a0),a3	;of all..
	bne.s	sfs_snext

	cmp.l	a0,a2			;..open FileHandles..
	beq.s	sfs_snext		;..to this file..

	move.l	XFH_CurrentPos(a0),d0
	cmp.l	d0,d1
	bcc.s	sfs_snext

	move.l	d0,d1			;..get highest Position
sfs_snext:
	move.l	d2,a0
	move.l	(a0),d2
	bne.s	sfs_scan

	move.l	32(sp),d0		;Offset
	move.l	36(sp),d2		;mode..
	beq.s	sfs_fromcurrent

	addq.l	#1,d2
	beq.s	sfs_begin		;off file beginning

	subq.l	#2,d2
	bne.w	sfs_seekerr		;..invalid

	move.l	XL_MSDE+MSDE_FSize(a3),d2 ;off end of file
	bra.s	sfs_offset
sfs_fromcurrent:
	move.l	XFH_CurrentPos(a2),d2
sfs_offset:
	move.l	d0,d3
	add.l	d2,d0
	scs	d2			;behind 4 GBytes or, when going back,..
	tst.l	d3
	spl	d3
	cmp.b	d2,d3
	beq.w	sfs_seekerr		;..not before the file
	bra.s	sfs_check
sfs_begin:
	tst.l	d0
	bpl.s	sfs_check
	cmp.l	XL_MSDE+MSDE_FSize(a3),d0
	bhi.w	sfs_seekerr		;less than 0 bytes??
sfs_check:
	cmp.l	d1,d0
	bcc.s	sfs_c1

	move.l	d1,d0			;dont pull the rug from under other accessors
sfs_c1:
	move.l	d0,d5			;the new length
	moveq.l	#0,d1
	bsr	ExClusters
	move.l	d0,d3			;# Clusters after..
	move.l	XL_MSDE+MSDE_FSize(a3),d0
	moveq.l	#0,d1
	bsr	ExClusters
	move.l	d0,d4			;..and before
	sub.l	d4,d3
	bcs.s	sfs_cut
	bne.w	sfs_append

;- - Cluster chain unchanged - - - - - - - - - - - - - - - -

	cmp.l	XFH_CurrentPos(a2),d5
	bcc.w	sfs_ok			;limit new Position..

	move.l	d5,XFH_CurrentPos(a2)	;..to new end of file
	clr.l	XFH_Cluster(a2)		;look it up
	bra.w	sfs_ok

;- - cut off clusters - - - - - - - - - - - - - - - - - - -

sfs_cut:
	move.l	a3,a0
	move.l	d4,d2
	add.l	d3,d2			;# remaining Clusters
	bne.s	sfs_upart

	bsr	FirstCluster
	moveq.l	#0,d3
	move.l	d0,d4			;free entire chain
	bsr.s	sfs_entry
	beq.w	sfs_failed
	bra.s	sfs_ufree
sfs_entry:				;the entry goes first
	move.l	a3,a0
	move.l	d5,d0
	moveq.l	#0,d1
	bsr	CutEntry
	tst.l	d0
	rts
sfs_upart:
	move.l	d2,d0
	subq.l	#1,d0
	bsr	ClusterAt		;Cluster n-1
	cmp.l	#FAT_READ_ERROR,d0
	beq.w	sfs_failed
	tst.l	d0
	ble.w	sfs_seekerr

	move.l	d0,d2
	bsr	NextCluster		;Cluster n..
	cmp.l	#FAT_READ_ERROR,d0
	beq.w	sfs_failed
	move.l	d0,d4
	bsr.s	sfs_entry
	beq.w	sfs_failed
	move.l	d2,d0
	moveq.l	#-1,d1
	bsr	PutFATEntry		;..= new end of chain
	tst.l	d0
	beq.w	sfs_failed
	moveq.l	#-1,d3
sfs_ufree:
	move.l	d4,d0
	bsr	FreeChain		;free Clusters n+1...?
	tst.l	d0
	beq.w	sfs_failed
	move.l	d2,XL_FileChain(a3)
	move.l	d5,XL_FilePos(a3)
	beq.s	sfs_uempty
	subq.l	#1,XL_FilePos(a3)	;the last byte
	bra.s	sfs_ufreed
sfs_uempty:
	clr.w	XL_MSDE+MSDE_1L(a3)
	tst.w	FATType(a4)
	bpl.s	sfs_ufreed
	clr.w	XL_MSDE+MSDE_1H(a3)
sfs_ufreed:
	exg.l	d3,d4			;for sfs_sdjust
	cmp.l	XFH_CurrentPos(a2),d5	;limit new Position..
	bcc.s	sfs_adjust

	move.l	d5,XFH_CurrentPos(a2)	;..to new end of file
	moveq.l	#0,d1			;empty file: extension remaps cluster 0
	tst.l	d5
	beq.s	sfs_u2
	moveq.l	#-1,d1
	move.l	ClusterMask(a4),d0
	and.l	d5,d0
	beq.s	sfs_u2

	move.l	d2,d1
sfs_u2:
	move.l	d1,XFH_Cluster(a2)
	bra.s	sfs_adjust

;- - append cluster  - - - - - - - - - - - - - - - - - - - -

sfs_append:
	move.l	d3,d1			;# Cluster to be appended
	add.l	d4,d3
	move.l	d4,d0
	bsr	GrowChain
	tst.l	d0
	bmi.w	sfs_failed
	beq.s	sfs_aok
	sub.l	d0,d3			;disk full, stop here..
	move.w	BlockShift(a4),d0
	add.w	ClusterShift(a4),d0
	lsl.l	d0,d3
	move.l	d3,d5			;..and limit new length
sfs_aok:
	move.l	d1,XL_FileChain(a3)
	move.l	d5,XL_FilePos(a3)
	beq.s	sfs_ok
	subq.l	#1,XL_FilePos(a3)	;the last byte
	move.l	XL_MSDE+MSDE_FSize(a3),d3
	bne.s	sfs_ok			;FindCluster serves handles at the old end
	move.l	a3,a0
	bsr	FirstCluster
	move.l	d0,d4

;- - adjust any affected open file handles - - - - - - - -

sfs_adjust:
	move.l	FileList(a4),d2
	bra.s	sfs_dnext
sfs_dloop:
	cmp.l	XFH_XLock(a0),a3
	bne.s	sfs_dnext

	cmp.l	XFH_Cluster(a0),d3
	bne.s	sfs_dnext

	move.l	d4,XFH_Cluster(a0)
sfs_dnext:
	move.l	d2,a0
	move.l	(a0),d2
	bne.s	sfs_dloop
sfs_ok:
	move.w	#1,XFH_Changed(a2)
	move.l	d5,XL_MSDE+MSDE_FSize(a3)
	move.l	d5,d0
sfs_end:
	movem.l	(sp)+,d2-d5/a2-a3
	rts

sfs_notmounted:
	move.w	#218,d0
	bra.s	sfs_error
sfs_diskprot:
	move.w	#214,d0
	bra.s	sfs_error
sfs_fileprot:
	move.l	a3,a0
	moveq.l	#2,d0
	bsr	ExMayDo			;exFAT: the w bit of the own entry
	beq	sfs_rwok
	move.w	#223,d0
	bra	sfs_error
sfs_seekerr:
	move.w	#219,d0
sfs_error:
	move.w	d0,ErrorNum(a4)
sfs_failed:
	moveq.l	#-1,d0
	bra.s	sfs_end

;--- alter the length of an exFAT file, 64-bit -------------
; <- struct FileHandleExtension *xfh, LONG offset (signed), LONG mode;
; -> LONG new length or -1 (the low longword; 2 Gbyte -1 if the file
;    is larger)

SetFileSizeLegacy:
	move.l	8(sp),d0		;offset
	moveq.l	#0,d1
	tst.l	d0
	bpl	sfl_sext
	moveq.l	#-1,d1
sfl_sext:
	move.l	12(sp),-(sp)		;mode
	move.l	d0,-(sp)		;offset low
	move.l	d1,-(sp)		;offset high
	move.l	12+4(sp),-(sp)		;xfh
	bsr	SetFileSizeEx
	add.w	#16,sp
	tst.l	d1
	bmi	sfl_end			;error: -1 in d0 as well
	bne	sfl_big
	tst.l	d0
	bpl	sfl_end
sfl_big:
	move.l	#$7fffffff,d0
sfl_end:
	rts

; <- struct FileHandleExtension *xfh, LONG offset high, ULONG offset
;    low, LONG mode;
; -> d0.l/d1.l = new length low/high, d1 = -1 and d0 = -1 on error

SX_NEWLO	= -4
SX_NEWHI	= -8
SX_CN		= -12			;clusters after
SX_CO		= -16			;clusters before

SetFileSizeEx:
	link.w	a5,#-16
	movem.l	d2-d7/a2-a3,-(sp)
	move.l	8(a5),a2		;&FileHandleExtension
	move.l	XFH_XLock(a2),a3	;&XLock
	move.l	XL_Volume(a3),d0
	cmp.l	VolumeNode(a4),d0
	bne	sx_notmounted
	moveq.l	#ID_VALIDATED,d0
	cmp.l	DiskState(a4),d0
	bne	sx_diskprot
	btst	#0,XL_MSDE+MSDE_Flags(a3)
	bne	sx_fileprot
sx_rwok:

;- - highest position of the other handles - - - - - - - - -

	moveq.l	#0,d6
	moveq.l	#0,d7
	move.l	FileList(a4),d2
	bra	sx_snext
sx_scan:
	cmp.l	XFH_XLock(a0),a3
	bne	sx_snext
	cmp.l	a0,a2
	beq	sx_snext
	move.l	XFH_PosHi(a0),d1
	cmp.l	d1,d7
	bhi	sx_snext
	bcs	sx_take
	move.l	XFH_CurrentPos(a0),d0
	cmp.l	d0,d6
	bcc	sx_snext
sx_take:
	move.l	XFH_PosHi(a0),d7
	move.l	XFH_CurrentPos(a0),d6
sx_snext:
	move.l	d2,a0
	move.l	(a0),d2
	bne	sx_scan

;- - new length - - - - - - - - - - - - - - - - - - - - - -

	move.l	20(a5),d1		;mode
	beq	sx_cur
	addq.l	#1,d1
	beq	sx_beg
	subq.l	#2,d1
	bne	sx_seekerr
	move.l	XL_MSDE+MSDE_FSize(a3),d4
	move.l	XL_MSDE+XMSDE_SizeHi(a3),d5
	bra	sx_add
sx_beg:
	moveq.l	#0,d4
	moveq.l	#0,d5
	bra	sx_add
sx_cur:
	move.l	XFH_CurrentPos(a2),d4
	move.l	XFH_PosHi(a2),d5
sx_add:
	add.l	16(a5),d4
	move.l	12(a5),d0
	addx.l	d0,d5
	bmi	sx_seekerr		;less than 0 bytes??
	cmp.l	d7,d5
	bhi	sx_known
	bcs	sx_raise
	cmp.l	d6,d4
	bcc	sx_known
sx_raise:
	move.l	d6,d4			;dont pull the rug from under other accessors
	move.l	d7,d5
sx_known:
	move.l	d5,d0
	move.w	BlockShift(a4),d1
	lsr.l	d1,d0
	bne	sx_toobig		;2^32 blocks, more than any volume
	move.l	d4,SX_NEWLO(a5)
	move.l	d5,SX_NEWHI(a5)
	move.l	d4,d0
	move.l	d5,d1
	bsr	ExClusters
	cmp.l	LastCluster(a4),d0
	bcc	sx_toobig		;more clusters than the volume has
	move.l	d0,SX_CN(a5)
	move.l	XL_MSDE+MSDE_FSize(a3),d0
	move.l	XL_MSDE+XMSDE_SizeHi(a3),d1
	bsr	ExClusters
	move.l	d0,SX_CO(a5)
	move.l	SX_CN(a5),d0
	cmp.l	SX_CO(a5),d0
	beq	sx_same
	bcs	sx_cut
	bra	sx_append

;- - cluster chain unchanged - - - - - - - - - - - - - - - -

sx_same:
	move.l	XFH_PosHi(a2),d0
	cmp.l	SX_NEWHI(a5),d0
	bcs	sx_ok
	bhi	sx_limit
	move.l	XFH_CurrentPos(a2),d0
	cmp.l	SX_NEWLO(a5),d0
	bls	sx_ok
sx_limit:
	move.l	SX_NEWLO(a5),XFH_CurrentPos(a2)	;limit new Position..
	move.l	SX_NEWHI(a5),XFH_PosHi(a2)	;..to new end of file
	clr.l	XFH_Cluster(a2)		;look it up
	bra	sx_ok

;- - cut off clusters - - - - - - - - - - - - - - - - - - -

sx_cut:
	move.l	a3,a0
	move.l	SX_CN(a5),d2		;# remaining clusters
	bne	sx_upart
	bsr	FirstCluster
	moveq.l	#0,d3
	move.l	d0,d4			;free entire chain
	bsr	sx_entry
	beq	sx_failed
	bra	sx_ufree
sx_entry:				;the entry goes first
	move.l	a3,a0
	move.l	SX_NEWLO(a5),d0
	move.l	SX_NEWHI(a5),d1
	bsr	CutEntry
	tst.l	d0
	rts
sx_upart:
	move.l	d2,d0
	subq.l	#1,d0
	bsr	ClusterAt
	cmp.l	#FAT_READ_ERROR,d0
	beq	sx_failed
	tst.l	d0
	ble	sx_seekerr
	move.l	d0,d2			;last remaining cluster
	bsr	NextCluster
	cmp.l	#FAT_READ_ERROR,d0
	beq	sx_failed
	move.l	d0,d4			;first cluster to free
	bsr	sx_entry
	beq	sx_failed
	move.l	d2,d0
	moveq.l	#-1,d1
	bsr	PutFATEntry		;new end of chain
	tst.l	d0
	beq	sx_failed
	moveq.l	#-1,d3
sx_ufree:
	move.l	d4,d0
	bsr	FreeChain		;free the clusters behind
	tst.l	d0
	beq	sx_failed
	move.l	d2,XL_FileChain(a3)
	bsr	sx_lastbyte
	move.l	SX_NEWLO(a5),d0
	or.l	SX_NEWHI(a5),d0
	bne	sx_ufreed
	clr.w	XL_MSDE+MSDE_1L(a3)	;empty file
	clr.w	XL_MSDE+MSDE_1H(a3)
	cmp.w	#-2,FATType(a4)
	bne	sx_ufreed
	clr.b	XL_MSDE+MSDE_unused1(a3)	;no run left to be contiguous
sx_ufreed:
	exg.l	d3,d4			;for sx_adjust
	move.l	XFH_PosHi(a2),d0
	cmp.l	SX_NEWHI(a5),d0
	bcs	sx_adjust
	bhi	sx_ulimit
	move.l	XFH_CurrentPos(a2),d0
	cmp.l	SX_NEWLO(a5),d0
	bls	sx_adjust
sx_ulimit:
	move.l	SX_NEWLO(a5),XFH_CurrentPos(a2)	;limit new Position..
	move.l	SX_NEWHI(a5),XFH_PosHi(a2)	;..to new end of file
	moveq.l	#0,d1			;empty file: extension remaps cluster 0
	move.l	SX_NEWLO(a5),d0
	or.l	SX_NEWHI(a5),d0
	beq	sx_u2
	moveq.l	#-1,d1
	move.l	ClusterMask(a4),d0
	and.l	SX_NEWLO(a5),d0
	beq	sx_u2
	move.l	d2,d1
sx_u2:
	move.l	d1,XFH_Cluster(a2)
	bra	sx_adjust

;- - append clusters - - - - - - - - - - - - - - - - - - - -

sx_append:
	move.l	SX_CN(a5),d3
	move.l	d3,d1
	move.l	SX_CO(a5),d0
	sub.l	d0,d1			;# clusters to be appended
	bsr	GrowChain
	tst.l	d0
	bmi	sx_failed
	move.l	d1,XL_FileChain(a3)
	tst.l	d0
	beq	sx_aok
	sub.l	d0,d3			;disk full, stop here..
	move.l	d3,d0
	move.w	BlockShift(a4),d1
	add.w	ClusterShift(a4),d1
	lsl.l	d1,d3
	move.l	d3,SX_NEWLO(a5)
	neg.w	d1
	add.w	#32,d1
	lsr.l	d1,d0
	move.l	d0,SX_NEWHI(a5)		;..and limit new length
sx_aok:
	bsr	sx_lastbyte
	tst.l	SX_CO(a5)
	bne	sx_ok			;FindCluster serves handles at the old end
	move.l	a3,a0
	bsr	FirstCluster
	move.l	d0,d4
	moveq.l	#0,d3

;- - adjust any affected open file handles - - - - - - - -

sx_adjust:
	move.l	FileList(a4),d2
	bra	sx_dnext
sx_dloop:
	cmp.l	XFH_XLock(a0),a3
	bne	sx_dnext
	cmp.l	XFH_Cluster(a0),d3
	bne	sx_dnext
	move.l	d4,XFH_Cluster(a0)
sx_dnext:
	move.l	d2,a0
	move.l	(a0),d2
	bne	sx_dloop
sx_ok:
	move.w	#1,XFH_Changed(a2)
	move.l	SX_NEWLO(a5),d0
	move.l	SX_NEWHI(a5),d1
	move.l	d0,XL_MSDE+MSDE_FSize(a3)
	move.l	d1,XL_MSDE+XMSDE_SizeHi(a3)
	cmp.l	XL_MSDE+XMSDE_VDLHi(a3),d1
	bhi	sx_end			;valid data stays
	bcs	sx_vcut
	cmp.l	XL_MSDE+XMSDE_VDL(a3),d0
	bcc	sx_end
sx_vcut:
	move.l	d0,XL_MSDE+XMSDE_VDL(a3) ;cut the valid data as well
	move.l	d1,XL_MSDE+XMSDE_VDLHi(a3)
sx_end:
	movem.l	(sp)+,d2-d7/a2-a3
	unlk	a5
	rts

sx_lastbyte:				;of the new size, for XL_FileChain
	move.l	SX_NEWLO(a5),d0
	move.l	SX_NEWHI(a5),d1
	subq.l	#1,d0
	bcc	sx_lb1
	subq.l	#1,d1
	bcc	sx_lb1
	moveq.l	#0,d0			;empty
	moveq.l	#0,d1
sx_lb1:
	move.l	d0,XL_FilePos(a3)
	move.l	d1,XL_FilePosHi(a3)
	rts

sx_notmounted:
	move.w	#218,d0
	bra	sx_error
sx_diskprot:
	move.w	#214,d0
	bra	sx_error
sx_fileprot:
	move.l	a3,a0
	moveq.l	#2,d0
	bsr	ExMayDo			;exFAT: the w bit of the own entry
	beq	sx_rwok
	move.w	#223,d0
	bra	sx_error
sx_toobig:
	move.w	#221,d0
	bra	sx_error
sx_seekerr:
	move.w	#219,d0
sx_error:
	move.w	d0,ErrorNum(a4)
sx_failed:
	moveq.l	#-1,d0
	moveq.l	#-1,d1
	bra	sx_end

;--- DOS packets with 64-bit values (OS4 family) -----------
; ACTION_CHANGE_FILE_POSITION64 8001, ACTION_GET_FILE_POSITION64 8002,
; ACTION_CHANGE_FILE_SIZE64 8003, ACTION_GET_FILE_SIZE64 8004.
; Packet: Res0 12 (-3 marks a 64-bit answer), Res2 16, Res1 24 (high
; longword first), Arg1 32 (handle, one longword), Arg2 40
; (64-bit offset, high longword first), Arg3 48 (mode).

Action64:
	cmp.w	#-2,FATType(a4)
	bne	s_unknown		;only exFAT has the 64-bit paths
	move.l	32(a2),d0
	bsr	CheckXFH
	tst.l	d0
	beq	a64_badfh
	move.l	d0,a3
	move.l	DP_Type(a2),d1
	cmp.w	#8002,d1
	beq	a64_getpos
	cmp.w	#8004,d1
	beq	a64_getsize
	move.l	48(a2),-(sp)		;mode
	move.l	44(a2),-(sp)		;offset low
	move.l	40(a2),-(sp)		;offset high
	move.l	a3,-(sp)
	cmp.w	#8001,d1
	beq	a64_chpos
	bsr	SetFileSizeEx
	bra	a64_chdone
a64_chpos:
	bsr	SeekFilePos64
a64_chdone:
	add.w	#16,sp
	tst.l	d1
	bmi	a64_false
a64_true:
	moveq.l	#-1,d0
	move.l	d0,24(a2)
	move.l	d0,28(a2)
	clr.l	16(a2)
	bra	a64_done
a64_getpos:
	move.l	XFH_CurrentPos(a3),d0
	move.l	XFH_PosHi(a3),d1
	bra	a64_value
a64_getsize:
	move.l	XFH_XLock(a3),a0
	move.l	XL_MSDE+MSDE_FSize(a0),d0
	move.l	XL_MSDE+XMSDE_SizeHi(a0),d1
a64_value:
	move.l	d1,24(a2)
	move.l	d0,28(a2)
	clr.l	16(a2)
	bra	a64_done
a64_badfh:
	move.w	#211,ErrorNum(a4)	;invalid lock
a64_false:
	clr.l	24(a2)
	clr.l	28(a2)
	moveq.l	#0,d0
	move.w	ErrorNum(a4),d0
	move.l	d0,16(a2)
	move.w	d0,LastDosError(a4)
	cmp.w	#8002,DP_Type+2(a2)
	beq	a64_minus
	cmp.w	#8004,DP_Type+2(a2)
	bne	a64_done
a64_minus:
	moveq.l	#-1,d0			;the getters answer -1 on errors
	move.l	d0,24(a2)
	move.l	d0,28(a2)
a64_done:
	moveq.l	#-3,d0
	move.l	d0,12(a2)
	bra	s_timer

;--- ACTION_EXAMINE_OBJECT64 26408, _NEXT64 26409, _FH64 26410 ---
; As the 32-bit packets, on a 260 byte FileInfoBlock in the MorphOS V51
; layout: fib_Size is 0 above 2 GBytes, the full size is in fib_Size64
; (228) and fib_NumBlocks64 (236), both as high and low longwords.

Action64E:
	cmp.w	#-2,FATType(a4)
	bne	s_unknown		;only exFAT has the 64-bit paths
	move.l	DP_Arg1(a2),d0
	cmp.l	#26410,DP_Type(a2)
	bne	a64e_lock
	bsr	CheckXFH
	tst.l	d0
	beq	a64e_badfh
	move.l	d0,a0
	move.l	XFH_XLock(a0),d0
	bra	a64e_go
a64e_lock:
	bsr	Ok2Read
	tst.l	d0
	beq	s_return
a64e_go:
	move.l	DP_Arg2(a2),d1
	lsl.l	#2,d1
	move.l	d1,a3			;&FileInfoBlock
	move.l	a3,-(sp)
	move.l	d0,-(sp)		;&XLock
	cmp.l	#26409,DP_Type(a2)
	beq	a64e_next
	bsr	ExamineKey
	bra	a64e_examined
a64e_next:
	bsr	ExamineNext
a64e_examined:
	addq.w	#8,sp
	tst.l	d0
	beq	s_return
	move.l	ExamSizeHi(a4),d1
	move.l	ExamSizeLo(a4),d0
	move.l	d1,FIB_Size64(a3)
	move.l	d0,FIB_Size64+4(a3)
	tst.l	d1
	bne	a64e_nosize
	tst.l	d0
	bpl	a64e_sized
a64e_nosize:
	clr.l	FIB_Size(a3)		;above 2 GBytes
a64e_sized:
	clr.l	FIB_NumBlocks64(a3)
	move.l	FIB_NumBlocks(a3),FIB_NumBlocks64+4(a3)
	clr.l	FIB_NumBlocks64+8(a3)	;pads, ActExtFlags, ReqExtFlags
	clr.l	FIB_NumBlocks64+12(a3)
	clr.l	FIB_NumBlocks64+16(a3)
	clr.l	FIB_NumBlocks64+20(a3)
	moveq.l	#TRUE,d0
	bra	s_return
a64e_badfh:
	move.w	#211,ErrorNum(a4)	;invalid lock
	moveq.l	#FALSE,d0
	bra	s_return

;--- intermediate dir refresh (user dir scan) --------------
; a0 <- &XLock
; d0 -> 0 (nothing to do), 1 (OK)

UpdateDir:
	tst.w	XL_Flags(a0)
	bmi.s	upd_start

	moveq.l	#0,d0
upd_end:
	rts

upd_start:
	movem.l	d2/a2-a3,-(sp)
	move.l	a0,a2			;&XLock
	and.w	#$7fff,XL_Flags(a2)	;avoid recursion
	moveq.l	#0,d2			;nothing done yet
	move.l	FileList(a4),a3
upd_scan:
	tst.l	(a3)
	beq.s	upd_done		;these were all open files

	tst.w	XFH_Changed(a3)
	beq.s	upd_next		;unchanged

	move.l	XFH_XLock(a3),a0
	move.l	XL_Parent(a0),d0
	cmp.l	d0,a2
	bne.s	upd_next		;not in this dir

	add.w	#XL_MSDE,a0
	bsr	WriteMSDE		;update dir entry
	moveq.l	#1,d2			;something done :)
upd_next:
	move.l	(a3),a3
	bra.s	upd_scan
upd_done:
	tst.l	d2
	beq.s	upd_ok			;if something done..

	pea	1.w
	move.l	a2,-(sp)
	bsr	TouchXLock		;..report this outside
	addq.l	#8,sp
upd_ok:
	move.l	d2,d0
	movem.l	(sp)+,d2/a2-a3
	bra.s	upd_end

;--- free object ------------------------------------------
; RemoveObj also deletes the dir entry, before anything is freed.
; a0 <- &XLock
; d0 -> BOOL ok

RemoveObj:
	moveq.l	#TRUE,d1
	bra.s	fo_start
FreeObj:
	moveq.l	#FALSE,d1
fo_start:
	movem.l	d2-d5/a2-a3,-(sp)
	move.w	d1,d5
	move.l	a0,a2			;&XLock
	cmp.w	#1,XL_OpenCnt(a2)
	bgt.w	fo_inuse		;in use

	move.b	XL_MSDE+MSDE_Flags(a2),d1
	btst	#3,d1
	bne.w	fo_inuse		;keep root dir!!!

	btst	#0,d1
	bne.w	fo_ro			;read only
fo_rwok:

	move.l	a2,a0
	bsr	FirstCluster
	move.l	d0,d4
	ble.w	fo_nochain

	btst	#4,d1
	beq.s	fo_freechain		;a file

	bsr	Cluster2Block
	move.l	d0,d2
fo_block:
	move.l	d2,d0
	beq.s	fo_freechain		;end of chain

	bsr	ReadDirBlock
	tst.l	d0
	beq	fo_failed		;read error

	move.l	d0,a3			;&Block contents
	moveq.l	#0,d3			;Offset
fo_entry:
	cmp.w	#-2,FATType(a4)
	bne	fo_fatentry
	move.b	(a3),d0
	beq	fo_freechain		;end of dir
	cmp.b	#$85,d0
	beq	fo_notempty		;an object in use
	bra	fo_enext
fo_fatentry:
	move.b	(a3),d0			;MSDE_Name[0]
	beq.s	fo_freechain		;end of dir

	cmp.b	#MSDEB_DELETED,d0
	beq.s	fo_enext

	cmp.b	#'.',d0
	beq.s	fo_enext

	moveq.l	#$3f,d0
	and.b	MSDE_Flags(a3),d0
	cmp.b	#$0f,d0
	bne.w	fo_notempty		;dir not empty
fo_enext:
	moveq.l	#MSDE_Sizeof,d0
	add.l	d0,a3
	add.w	d0,d3
	cmp.w	BlockSize(a4),d3
	bcs.s	fo_entry

	move.l	d2,d0
	bsr	NextBlock
	move.l	d0,d2
	bra.s	fo_block
fo_nochain:
	tst.w	d5
	beq.s	fo_reset
fo_freechain:
	move.l	a2,a0			;the entry goes first
	tst.w	d5
	beq.s	fo_cut
	bsr	DeleteXLock
	bra.s	fo_unlinked
fo_cut:
	moveq.l	#0,d0
	moveq.l	#0,d1
	bsr	CutEntry
fo_unlinked:
	tst.l	d0
	beq.w	fo_failed
	move.l	d4,d0
	ble.s	fo_reset		;no Cluster chain
	bsr	FreeChain		;free Cluster chain..
	tst.l	d0
	beq.s	fo_failed
fo_reset:
	clr.l	XL_MSDE+MSDE_FSize(a2)
	clr.w	XL_MSDE+MSDE_1L(a2)	;..and delete link..
	tst.w	FATType(a4)
	bpl.s	fo_2

	clr.w	XL_MSDE+MSDE_1H(a2)	;..to it
fo_2:
	clr.l	XL_FilePos(a2)		;reset append pointer
	clr.l	XL_FileChain(a2)
	clr.l	XL_FilePosHi(a2)
	cmp.w	#-2,FATType(a4)
	bne	fo_3
	clr.l	XL_MSDE+XMSDE_SizeHi(a2)	;overlaps ExtNum on FAT
	clr.l	XL_MSDE+XMSDE_VDL(a2)
	clr.l	XL_MSDE+XMSDE_VDLHi(a2)
	clr.b	XL_MSDE+MSDE_unused1(a2)	;no run left to be contiguous
fo_3:
	pea	1.w
	move.l	XL_Parent(a2),-(sp)	;set date of parent..
	bsr	TouchXLock		;..dir
	addq.l	#8,sp
fo_ok:
	moveq.l	#TRUE,d0
fo_end:
	movem.l	(sp)+,d2-d5/a2-a3
	rts

fo_inuse:
	move.w	#202,d1
	bra.s	fo_error
fo_readonly:
	move.w	#222,d1
	bra.s	fo_error
fo_notempty:
	move.w	#216,d1
fo_error:
	move.w	d1,ErrorNum(a4)
fo_failed:
	moveq.l	#FALSE,d0
	bra.s	fo_end

fo_ro:
	move.l	a2,a0
	moveq.l	#0,d0
	bsr	ExMayDo			;exFAT: the d bit of the own entry
	beq	fo_rwok
	bra	fo_readonly

;--- delete dir or file ------------------------------------
; <- struct XLock *base dir, BPTR_BSTR Name;
; -> BOOL ok;

DeleteObj:
	link.w	a5,#0
	move.l	a2,-(sp)

	pea	(EXCLUSIVE_LOCK).w
	move.l	12(a5),-(sp)
	move.l	8(a5),-(sp)
	bsr	LocateObj
	add.w	#12,sp
	move.l	d0,a2
	tst.l	d0
	beq.s	do_error		;not found

	cmp.w	#-2,FATType(a4)
	beq	do_exfat
	move.l	a2,a0
	bsr	RemoveObj
	tst.w	d0
	beq.s	do_close		;no permission
do_freed:
	move.l	a2,a1
	bsr	CloseXLock
	moveq.l	#TRUE,d0		;"OK"
	bra.s	do_end
do_close:
	move.l	a2,a1
	bsr	CloseXLock
do_error:
	moveq.l	#FALSE,d0
do_end:
	move.l	(sp)+,a2
	unlk	a5
	rts
do_exfat:
	move.l	d2,-(sp)
	lea	XL_MSDE(a2),a0
	bsr	ExGetExtras
	move.l	d0,d2			;entries that may own clusters
	bmi	do_xfail
	move.l	a2,a0
	bsr	RemoveObj
	tst.w	d0
	beq	do_xfail		;no permission
	move.l	d2,d0
	beq	do_xend
	bsr	ExFreeExtras
do_xend:
	move.l	(sp)+,d2
	bra	do_freed
do_xfail:
	move.l	(sp)+,d2
	bra	do_close

;--- set file or dir date ----------------------------------
; <- struct XLock *base dir, BPTR_BSTR Name, struct DateStamp *date;
; -> BOOL ok;

SetFileDate:
	link.w	a5,#-12
	move.l	a2,-(sp)
	pea	INTERNAL_MODE&EXCLUSIVE_LOCK
	move.l	12(a5),-(sp)
	move.l	8(a5),-(sp)
	bsr	LocateObj
	add.w	#12,sp
	move.l	d0,a2
	tst.l	d0
	beq.s	sfd_error

	move.l	16(a5),a0
	addq.l	#8,a0
	move.l	a5,a1
	move.l	(a0),d0			;DS_Ticks
	move.l	#60*50,d1
	UDIVMOD32
	move.l	d1,-(a1)
	add.l	-(a0),d0		;DS_Mins
	moveq.l	#(24*60)>>5,d1
	lsl.l	#5,d1
	UDIVMOD32
	move.l	d1,-(a1)
	add.l	-(a0),d0		;DS_Days
	move.l	d0,-(a1)
	pea	-12(a5)
	bsr	Date2MS
	addq.l	#4,sp
	swap	d0
	move.l	d0,XL_MSDE+MSDE_Time(a2)
	cmp.w	#-2,FATType(a4)
	bne.s	sfd_write
	move.l	-4(a5),d1		;ticks of the minute
	add.l	d1,d1
	divu.w	#200,d1
	swap	d1
	move.b	d1,XL_MSDE+XMSDE_MMilSecs(a2) ;exFAT: 0.00 ~ 1.99 seconds
sfd_write:
	lea	XL_MSDE(a2),a0
	bsr	WriteMSDE
	move.l	a2,a1
	bsr	CloseXLock
	moveq.l	#TRUE,d0		;"OK"
sfd_end:
	move.l	(sp)+,a2
	unlk	a5
	rts

sfd_error:
	moveq.l	#FALSE,d0
	bra.s	sfd_end

;--- Hacker commands ---------------------------------------
; <- struct XLock *dir, BPTR_BSTR Name, BPTR_BSTR comment;
; -> BOOL ok;

SetComment:
	link.w	a5,#0
	movem.l	d2/a2,-(sp)
	move.l	16(a5),d0
	beq.w	sc_null			;"no comment"

	lsl.l	#2,d0
	move.l	d0,a0
	moveq.l	#0,d2
	move.b	(a0)+,d2		;a0 = &comment
	cmp.w	#-2,FATType(a4)
	beq	sc_exfat
	cmp.b	#'!',(a0)+
	bne.w	sc_error		;not a command
sc_command:

	lea	sc_words(pc),a1
	bsr	sc_scan
	move.w	d0,d2
	beq.w	sc_error		;no valid command

	cmp.w	#-2,FATType(a4)
	bne	sc_notex
	cmp.w	#1,d2
	beq	sc_error		;scandisk knows FAT only
	cmp.w	#3,d2
	bhi	sc_error		;so do file and dir
sc_notex:
	subq.w	#1,d2
	beq.s	sc_scandisk

	subq.w	#1,d2
	beq.s	sc_erase

	subq.w	#1,d2
	bne.s	sc_transform

	bsr	SetOptions
	bra.w	sc_end
sc_scandisk:
	move.l	FileList(a4),a0
	bra.s	sc_sdnext
sc_sdscan:
	move.l	XFH_XLock(a0),a1
	move.l	XL_Volume(a1),d0
	cmp.l	VolumeNode(a4),d0
	beq.s	sc_sdopen		;repairs would cut open files
	move.l	d1,a0
sc_sdnext:
	move.l	(a0),d1
	bne.s	sc_sdscan
	bsr	ScanDisk
	bra.w	sc_end
sc_sdopen:
	move.w	#202,d1
	bra	sc_refuse
sc_erase:
	bsr	SecurityErase
	bra	sc_end
sc_transform:
	pea	INTERNAL_MODE&EXCLUSIVE_LOCK
	move.l	12(a5),-(sp)
	move.l	8(a5),-(sp)
	bsr	LocateObj
	add.w	#12,sp
	move.l	d0,a2
	tst.l	d0
	beq.s	sc_end			;Object in use or not found

	btst	#3,XL_MSDE+MSDE_Flags(a2)
	bne.s	sc_closexlock		;better dont touch root dir

	subq.w	#1,d2
	bne.s	sc_2dir

;- - dir -> file - - - - - - - - - - - - - - - - - - - - - -

	bclr	#4,XL_MSDE+MSDE_Flags(a2)
	beq.s	sc_closexlock		;already is a file

	moveq.l	#0,d2
	move.l	a2,a0
	bsr	FirstCluster
	tst.l	d0
	ble.s	sc_2f2

	bsr	Cluster2Block
sc_2floop:
	addq.l	#1,d2			;# dir blocks..
	bsr	NextBlock
	tst.l	d0
	bne.s	sc_2floop
sc_2f2:
	move.w	BlockShift(a4),d0
	lsl.l	d0,d2			  ;..* Block length..
	move.l	d2,XL_MSDE+MSDE_FSize(a2) ;..= file length
	bra.s	sc_writeback

;- - file -> dir - - - - - - - - - - - - - - - - - - - - - -

sc_2dir:
	bset	#4,XL_MSDE+MSDE_Flags(a2)
	bne.s	sc_closexlock		;already is dir

	clr.l	XL_MSDE+MSDE_FSize(a2)

sc_writeback:
	lea	XL_MSDE(a2),a0
	bsr	WriteMSDE
sc_closexlock:
	move.l	a2,a1
	bsr	CloseXLock
	moveq.l	#TRUE,d0
sc_end:
	movem.l	(sp)+,d2/a2
	unlk	a5
	rts

sc_error:
	move.w	#209,d1			;for uninformed people..
sc_refuse:
	move.w	d1,ErrorNum(a4)
	moveq.l	#0,d0			;..we play dumb.
	bra.s	sc_end

sc_null:
	cmp.w	#-2,FATType(a4)
	bne	sc_error
	moveq.l	#0,d2			;exFAT: removes the comment
	lea	sc_words(pc),a0
	bra	sc_excomm

; exFAT: a command word after ! is a command, anything else a comment
sc_exfat:
	tst.w	d2
	beq	sc_excomm		;no comment
	cmp.b	#'!',(a0)
	bne	sc_excomm
	move.l	a0,-(sp)
	addq.l	#1,a0
	lea	sc_words(pc),a1
	bsr	sc_scan
	move.l	(sp)+,a0
	tst.w	d0
	beq	sc_excomm
	addq.l	#1,a0
	bra	sc_command
sc_excomm:
	moveq.l	#MAXCOMMENT,d0
	cmp.w	d0,d2
	bhi	sc_toobig
	move.l	a0,-(sp)
	pea	INTERNAL_MODE&EXCLUSIVE_LOCK
	move.l	12(a5),-(sp)
	move.l	8(a5),-(sp)
	bsr	LocateObj
	add.w	#12,sp
	move.l	(sp)+,a1		;&comment
	move.l	d0,a2
	tst.l	d0
	beq	sc_end			;Object in use or not found
	lea	XL_MSDE(a2),a0
	move.l	a1,-(sp)
	bsr	ExCurProt
	move.l	(sp)+,a1
	move.l	d1,XL_MSDE+XMSDE_Prot(a2)
	tst.b	XL_MSDE+XMSDE_Meta(a2)
	bmi	sc_exowner
	clr.l	XL_MSDE+XMSDE_Owner(a2)	;valid with own entries only
sc_exowner:
	move.b	XL_MSDE+XMSDE_Meta(a2),-(sp)
	moveq.l	#-$80,d0
	and.b	XL_MSDE+XMSDE_Meta(a2),d0
	or.b	d2,d0
	move.b	d0,XL_MSDE+XMSDE_Meta(a2) ;new comment length
	move.l	a2,a0
	bsr	ExSetMeta
	tst.l	d0
	bne	sc_exok
	move.b	(sp),XL_MSDE+XMSDE_Meta(a2) ;old comment still there
sc_exok:
	addq.l	#2,sp
	move.l	d0,d2
	move.l	a2,a1
	bsr	CloseXLock
	move.l	d2,d0
	bra	sc_end
sc_toobig:
	move.w	#220,ErrorNum(a4)	;comment too big
	moveq.l	#0,d0
	bra	sc_end

; a0 <-> &comment string
; a1 <-  &recognized words
; d0  -> # found word or 0

sc_scan:
	movem.l	d1/a1-a2,-(sp)
	move.l	a0,a2
	moveq.l	#1,d0
sc_sloop:
	move.b	(a1)+,d1
	beq.s	sc_send			;word found

	cmp.b	(a0)+,d1
	beq.s	sc_sloop		;on mismatch..
sc_skip:
	tst.b	(a1)+
	bne.s	sc_skip			;..try next word

	tst.b	(a1)
	beq.s	sc_serror		;end of list, thats it!

	move.l	a2,a0
	addq.l	#1,d0
	bra.s	sc_sloop
sc_send:
	movem.l	(sp)+,d1/a1-a2
	rts

sc_serror:
	moveq.l	#0,d0
	bra.s	sc_send

sc_words:
	dc.b	"scandisk",0
	dc.b	"erase",0
	dc.b	"control ",0
	dc.b	"file",0
	dc.b	"dir",0,0
	even

;--- change settings ---------------------------------------
; a0 <- &string
; d0 -> -1 (OK)

SetOptions:
	move.l	d2,-(sp)
so_on:
	moveq.l	#-1,d2
so_char:
	move.b	(a0)+,d0
	cmp.b	#' ',d0
	bcs.s	so_end			;thats all

	cmp.b	#'+',d0
	beq.s	so_on			;turn the following ON..

	cmp.b	#'-',d0
	beq.s	so_off			;..or OFF

	cmp.b	#'n',d0
	beq.s	so_escape		;+n<char>: escape character, -n: none
	lea	so_tab(pc),a1
so_test:
	move.w	(a1)+,d1
	beq.s	so_char			;unknown option

	cmp.b	d0,d1
	bne.s	so_test

	lsr.w	#8,d1
	move.w	CmdFlags(a4),d0
	tst.w	d2
	beq.s	so_clear

	bset	d1,d0
	bra.s	so_write
so_clear:
	bclr	d1,d0
so_write:
	move.w	d0,CmdFlags(a4)
	bra.s	so_char
so_off:
	moveq.l	#0,d2
	bra.s	so_char
so_escape:
	tst.w	d2
	bne.s	so_echar
	clr.b	EscChar(a4)		;no escapes, characters outside the code page as _
	bra.s	so_char
so_echar:
	move.b	(a0)+,d0
	cmp.b	#' ',d0
	bcs.s	so_end
	lea	so_escs(pc),a1
so_etest:
	move.b	(a1)+,d1
	beq.s	so_char			;not allowed, keep the old one
	cmp.b	d0,d1
	bne.s	so_etest
	move.b	d0,EscChar(a4)
	bra.s	so_char
so_end:
	moveq.l	#-1,d0
	move.l	(sp)+,d2
	rts

so_tab:
	dc.b	2,"s"
	dc.b	3,"u"
	dc.b	8,"d"
	dc.b	9,"D"
	dc.b	10,"L"
	dc.b	11,"l"
	dc.b	12,"q"
	dc.b	13,"m"
	dc.b	14,"e"
	dc.w	0
so_escs:
	dc.b	"%!$@^`",0		;legal in FAT and AmigaDOS names, no pattern
	even

;--- local vars for ScanDisk() and SecurityErase() ---------

SD_CLUSTERS	= -4
SD_DONE		= -8
SD_BLOCKBUF	= -12
SD_WINDOW	= -16
SD_RASTPORT	= -20
SD_TEXTHEIGHT	= -22
SD_TEXTWIDTH	= -24
SD_TEXTY	= -26
SD_TEXTX	= -28
SD_BARHEIGHT	= -30
SD_BARWIDTH	= -32
SD_BARY		= -34
SD_BARX		= -36
SD_BARPOS	= -38
SD_C1		= -39
SD_C4		= -40
SD_C0		= -41
SD_C5		= -42
SD_C2		= -43
SD_C3		= -44
SD_LASTKEY	= -46
SD_LASTQUAL	= -48
SD_STEPMASK	= -52
SD_ERRORS	= -56
SD_OPENCHAINS	= -60
SD_VOIDLINKS	= -64
SD_FILESIZES	= -68
SD_LOSTCHAINS	= -72
SD_LOSTCLUSTERS	= -76
SD_TITLE	= -76-120
SD_STRINGBUF	= -76-320

; d0, a3 -> &128 KBytes of zeros or 0

se_buffer:
	moveq.l	#2,d0
	swap	d0
	moveq.l	#MEMF_CLEAR>>16,d1
	swap	d1
	or.l	BufMemType(a4),d1
	CALLEXEC AllocMem
	move.l	d0,a3
	rts

;--- zero out unused Cluster -------------------------------

SecurityErase:
	link.w	a5,#SD_STRINGBUF
	movem.l	d2-d6/a2-a3,-(sp)
	move.l	FreeClusters(a4),d3
	beq.w	se_end			;nothing to do

	move.l	d3,SD_CLUSTERS(a5)
	clr.l	SD_DONE(a5)

;- - open progresss window - - - - - - - - - - - - - - - - -

	move.l	d3,d0
	LOG2
	subq.w	#6,d0			;update progress display in 64..
	bpl.s	se_1

	moveq.l	#0,d0
se_1:
	moveq.l	#0,d1
	bset	d0,d1
	move.l	d1,SD_STEPMASK(a5)	;..steps
	bsr	OpenProgWindow
	move.l	d0,SD_WINDOW(a5)
	bsr	sd_initwingfx

;- - zero blocks - - - - - - - - - - - - - - - - - - - - - -

	sub.l	a3,a3			;still no zero buffer
	move.l	UIText+14*4(a4),a0
	bsr	sd_text
	moveq.l	#2,d2			;Cluster #
	clr.l	SD_OPENCHAINS(a5)	;here: # zeroed Clusters
	moveq.l	#-1,d6			;try CFA_ERASE_SECTORS..
	btst	#4,CmdFlags+1(a4)
	bne.s	se_swath

	moveq.l	#0,d6			;..or not
	bsr	se_buffer
	tst.l	d0
	beq.w	se_stop
se_swath:
	move.l	SD_OPENCHAINS(a5),d0
	add.l	d0,SD_DONE(a5)
	bsr	sd_bar			;update progresss bar
	cmp.w	#KEY_ESC,SD_LASTKEY(a5)
	beq.w	se_stop			;user stop

	move.l	LastCluster(a4),d3
	addq.l	#1,d3
	sub.l	d2,d3
	ble.w	se_done

	moveq.l	#0,d4			;part start
se_count:
	move.l	d2,d0
	cmp.w	#-2,FATType(a4)
	bne	se_fat
	bsr	ExClusterUsed
	bra	se_test
se_fat:
	bsr	GetFATEntry
se_test:
	tst.l	d0
	beq.s	se_free

	tst.l	d4
	beq.s	se_cnext		;find next free Cluster
	bra.s	se_flush		;part ends here
se_free:
	tst.l	d4
	bne.s	se_1more

	move.l	d2,d4			;part begins here
	moveq.l	#0,d5
se_1more:
	cmp.l	SD_STEPMASK(a5),d5
	bcc.s	se_flush

	addq.l	#1,d5			;continue part
se_cnext:
	addq.l	#1,d2
	subq.l	#1,d3
	bgt.s	se_count
se_flush:
	clr.l	SD_OPENCHAINS(a5)
	move.l	d4,d0
	beq.s	se_swath

	move.l	d5,SD_OPENCHAINS(a5)
	bsr	Cluster2Block
	add.l	FirstBlock(a4),d0
	move.l	d0,d4			;absolute Block #
	move.w	ClusterShift(a4),d0
	lsl.l	d0,d5			;# blocks
	tst.l	d6
	beq.s	se_write

	move.l	d4,d0
	move.l	d5,d1
	move.l	d6,a0
	bsr	_Write			;use CFA_ERASE_SECTORS
	cmp.l	d0,d5
	beq	se_swath

	bsr	se_buffer
	tst.l	d0
	beq.s	se_stop			;no zero buffer
se_write:
	moveq.l	#0,d6
	moveq.l	#17,d0
	sub.w	BlockShift(a4),d0
	moveq.l	#0,d1
	bset	d0,d1			;blocks/buffer
	cmp.l	d1,d5
	bcc.s	se_w1

	move.l	d5,d1
se_w1:
	move.l	d1,-(sp)
	move.l	d4,d0
	move.l	a3,a0
	bsr	_Write			;zero fill
	move.l	(sp)+,d1
	cmp.l	d0,d1
	bne.s	se_stop

	add.l	d1,d4
	sub.l	d1,d5
	bgt.s	se_write
	bra.w	se_swath
se_done:

;- - all done! - - - - - - - - - - - - - - - - - - - - - - -

se_stop:
	move.l	a3,d0
	beq.s	se_update

	moveq.l	#2,d0
	swap	d0
	move.l	a3,a1
	CALLEXEC FreeMem
se_update:
	moveq.l	#-1,d0
	bsr	UpdateDisk
	move.l	SD_WINDOW(a5),d0
	beq.s	se_end

	move.l	d0,a0
	CALLINT	CloseWindow
se_end:
	movem.l	(sp)+,d2-d6/a2-a3
	unlk	a5
	rts

;--- check and repair file system --------------------------
; d0 -> # errors or -1

;temporary UBYTE[numOfClusters]: bit...
;	0 = "last,.."
;	1 = "..used,.."
;	2 = "..first Cluster of a chain"
;	3 = "Cluster claimed by a file or dir"

ScanDisk:
	ZCLRL_INIT d0
	ZCLRL	ReadFailures(a4),d0	;this check owns its read-error result
	ZCLRW	SeekCount(a4),d0	;repairs cut chains
	move.w	#1,ScanActive(a4)
	ZCLRW	CheckComplete(a4),d0
	link.w	a5,#SD_STRINGBUF
	movem.l	d2-d7/a2-a3,-(sp)
	lea	SD_ERRORS(a5),a1
	ZCLRL	(a1),d0
	ZCLRL	-(a1),d0
	ZCLRL	-(a1),d0
	ZCLRL	-(a1),d0
	ZCLRL	-(a1),d0
	ZCLRL	-(a1),d0
	move.l	LastCluster(a4),d3
	addq.l	#1,d3
	move.l	d3,SD_CLUSTERS(a5)
	ZCLRL	SD_DONE(a5),d0
	move.l	d3,d0
	move.l	#MEMF_CLEAR,d1
	CALLEXEC AllocMem
	move.l	d0,a3
	tst.l	d0
	beq.w	sd_nomem
	bsr	MarkFSInfoUnknown
	tst.l	d0
	beq.w	sd_freebuf

;- - open progresss window - - - - - - - - - - - - - - - - -

	move.l	d3,d0
	LOG2
	subq.w	#6,d0			;update progress bar in 64..
	moveq.l	#0,d1
	bset	d0,d1
	subq.l	#1,d1
	move.l	d1,SD_STEPMASK(a5)	;..steps
	bsr	OpenProgWindow
	move.l	d0,SD_WINDOW(a5)
	bsr	sd_initwingfx

;- - a forest hike - - - - - - - - - - - - - - - - - - - - -

	move.l	UIText+9*4(a4),a0
	bsr	sd_text
	moveq.l	#0,d7			;root level
	moveq.l	#0,d6			;parent link to root always 0
	move.l	RootCluster(a4),d0
	bra.s	sd_tstart
sd_tcluster:
	move.l	d0,d6			;dir Cluster #
sd_tstart:
	cmp.w	#KEY_ESC,SD_LASTKEY(a5)
	beq.w	sd_tabort		;user stop

	bsr	sd_getchain
	move.l	d6,d0
	bsr	Cluster2Block
	move.l	d0,d5			;dir Block #
	moveq.l	#0,d4			;Offset
sd_tblock:
	move.l	d5,d0
	beq.w	sd_tup			;end of chain

	bsr	ReadDirBlock
	tst.l	d0
	beq.w	sd_tabort		;unreadable directory: incomplete check

	move.l	d0,a2
	add.l	d4,a2			;&dir entry
	move.l	a0,SD_BLOCKBUF(a5)
sd_tentry:
	move.b	(a2),d0
	beq.w	sd_tup			;end of dir

	cmp.b	#MSDEB_DELETED,d0
	beq.w	sd_tenext		;deleted

	moveq.l	#$3f,d1
	and.b	MSDE_Flags(a2),d1
	cmp.b	#$0f,d1
	beq.w	sd_tenext		;a long name entry

	btst	#3,d1
	bne.w	sd_tenext		;Disk name entry

	moveq.l	#0,d0
	tst.w	FATType(a4)
	bpl.s	sd_t1

	move.w	MSDE_1H(a2),d0
	ReverseW d0
	swap	d0
sd_t1:
	move.w	MSDE_1L(a2),d0
	ReverseW d0			;link cluster #
	btst	#4,d1
	beq.s	sd_tfile

	cmp.b	#'.',(a2)
	bne.s	sd_tuserdir

	cmp.b	#'.',1(a2)
	beq.s	sd_tbacklink

	cmp.l	d6,d0
	beq.w	sd_tenext		;self link OK

	move.l	d6,d1
	bra.s	sd_tsetchain
sd_tuserdir:				;turn subdirs..
	cmp.l	RootCluster(a4),d0
	beq.s	sd_tudfix

	moveq.l	#2,d1
	cmp.l	d1,d0
	bcs.s	sd_tudfix		;..with too small or..

	cmp.l	d3,d0			;..too large cluster #..
	bcs.w	sd_tdown
sd_tudfix:
	ZCLRL_INIT d1
	ZCLRL	MSDE_FSize(a2),d1	;..into empty..
	and.b	#$ef,MSDE_Flags(a2)	;..files
	moveq.l	#0,d1
	bra.s	sd_tsetchain
sd_tbacklink:
	tst.l	d7
	beq.s	sd_tenext		;irrelevant in root dir

	move.l	8(sp),d1
	cmp.l	d1,d0
	beq.s	sd_tenext		;parent link OK
sd_tsetchain:
	addq.l	#1,SD_VOIDLINKS(a5)
	ReverseW d1
	move.w	d1,MSDE_1L(a2)
	tst.w	FATType(a4)
	bpl.s	sd_tupdate

	swap	d1
	ReverseW d1
	move.w	d1,MSDE_1H(a2)
	bra.s	sd_tupdate
sd_tfile:
	move.l	MSDE_FSize(a2),d2
	move.l	d2,d1
	or.l	d0,d1
	beq.s	sd_tf1			;leere file without cluster chain OK

	cmp.l	RootCluster(a4),d0
	beq.s	sd_tudfix

	moveq.l	#2,d1
	cmp.l	d1,d0
	bcs.s	sd_tudfix		;cluster # too small..

	cmp.l	d3,d0			;..or too large
	bcc.s	sd_tudfix
sd_tf1:
	bsr	sd_getchain
	move.w	BlockShift(a4),d1
	add.w	ClusterShift(a4),d1
	ReverseL d2
	add.l	ClusterMask(a4),d2
	lsr.l	d1,d2
	cmp.l	d2,d0
	beq.s	sd_tenext		;file length fits

	lsl.l	d1,d0
	ReverseL d0
	move.l	d0,MSDE_FSize(a2)
	addq.l	#1,SD_FILESIZES(a5)
sd_tupdate:
	move.l	SD_BLOCKBUF(a5),a0
	move.l	a2,d0
	bsr	BlockChanged
sd_tenext:
	moveq.l	#MSDE_Sizeof,d0
	add.l	d0,a2
	add.w	d0,d4
	cmp.w	BlockSize(a4),d4
	bcs.w	sd_tentry
sd_tbnext:
	moveq.l	#0,d4
	move.l	d5,d0
	bsr	NextBlock
	move.l	d0,d5
	bra.w	sd_tblock

sd_tdown:
	tst.l	MSDE_FSize(a2)		;dirs should have..
	beq.s	sd_td1

	ZCLRL_INIT d1
	ZCLRL	MSDE_FSize(a2),d1	;..no file length
	move.l	SD_BLOCKBUF(a5),a0
	move.l	a2,d0
	bsr	BlockChanged
	addq.l	#1,SD_FILESIZES(a5)
sd_td1:
	moveq.l	#50,d1
	cmp.l	d1,d7
	bcc.s	sd_tenext		;stack overflow

	addq.l	#1,d7
	movem.l	d4-d6,-(sp)
	bra.w	sd_tcluster		;enter sub dir

sd_tup:
	subq.l	#1,d7
	bmi.s	sd_fatscan		;all done!

	movem.l	(sp)+,d4-d6		;resume parent dir
	add.w	#MSDE_Sizeof,d4
	cmp.w	BlockSize(a4),d4
	bcs.w	sd_tblock
	bra.s	sd_tbnext

sd_tabort:
	subq.l	#1,d7
	bmi.w	sd_abort

	movem.l	(sp)+,d4-d6		;clean up stack
	bra.s	sd_tabort

;- - analyze FAT - - - - - - - - - - - - - - - - - - - - - -

sd_fatscan:
	move.l	UIText+10*4(a4),a0
	bsr	sd_text
	move.l	a3,a2
	addq.l	#2,a2
	moveq.l	#2,d2
sd_fcluster:
	cmp.w	#KEY_ESC,SD_LASTKEY(a5)
	beq.w	sd_abort		;user stop

	move.b	(a2),d4
	btst	#3,d4
	bne.s	sd_fnext		;already registered

	addq.l	#1,SD_DONE(a5)
	move.l	d2,d0
	bsr	GetFATEntry
	move.l	d0,d5			;link..
	beq.s	sd_ffree
	bmi.s	sd_flast

	moveq.l	#2,d1
	cmp.l	d1,d0
	bcs.s	sd_fcut			;..outside..

	cmp.l	d3,d0
	bcc.s	sd_fcut			;..data area..

	cmp.l	d2,d0
	beq.s	sd_fcut			;..or to self

	move.l	a3,a0
	add.l	d0,a0
	move.b	(a0),d0
	beq.s	sd_f1			;get chain at end..

	moveq.l	#%1100,d1
	and.b	d0,d1
	cmp.b	#%0100,d1		;..or at start..
	bne.s	sd_fcut			;already in use
sd_f1:
	and.b	#%1011,d0		;..enlarged
	or.b	#%0010,d0
	move.b	d0,(a0)
	moveq.l	#%0110,d0
	bra.s	sd_fused
sd_ffree:
	tst.b	d4
	beq.s	sd_fnext		;a free cluster

	subq.l	#1,FreeClusters(a4)
sd_fcut:
	move.l	d2,d0
	moveq.l	#-1,d1
	bsr	PutFATEntry		;terminate chain here
sd_flast:
	moveq.l	#%0111,d0
sd_fused:
	addq.l	#1,SD_LOSTCLUSTERS(a5)
	tst.b	d4
	beq.s	sd_f2			;if its referenced,..

	and.b	#%0011,d0		;..its no start cluster
sd_f2:
	move.b	d0,(a2)
sd_fnext:
	addq.l	#1,a2
	addq.l	#1,d2
	move.l	SD_STEPMASK(a5),d0
	and.l	d2,d0
	bne.s	sd_fn2			;from time to time..

	bsr	sd_bar			;..update progress bar
sd_fn2:
	cmp.l	d3,d2
	bcs.w	sd_fcluster

;- - salvage lost cluster chains - - - - - - - - - - - - - -

	move.l	UIText+11*4(a4),a0
	bsr	sd_text
	sub.w	#20,sp
	move.l	sp,d2
	addq.l	#3,d2
	lsr.l	#2,d2			;BPTR_BSTR file name
	move.l	d2,d0
	lsl.l	#2,d0
	move.l	d0,a1
	move.l	#12<<24+"fil",(a1)+
	move.l	#"e000",(a1)+
	move.l	#"/.ch",(a1)+		;'/'='0'-1
	move.w	#"k"<<8,(a1)		;preset filename
	moveq.l	#2,d4
	move.l	a3,a2
	addq.l	#2,a2
sd_lostsearch:
	moveq.l	#%1100,d0
	and.b	(a2)+,d0
	cmp.b	#%0100,d0
	bne.w	sd_lsnext

	move.l	d4,d5
	moveq.l	#0,d6
sd_lscluster:
	addq.l	#1,d6
	move.l	d5,d0
	bsr	GetFATEntry		;get chain length
	move.l	d0,d5
	bgt.s	sd_lscluster
sd_lsname:
	move.l	d2,d0
	lsl.l	#2,d0
	addq.l	#8,d0
	move.l	d0,a1			;&last digit in file name
sd_lsbump:
	move.b	(a1),d0
	addq.b	#1,d0			;Name: bump #..
	move.b	d0,(a1)
	cmp.b	#'9'+1,d0
	bcs.s	sd_lsfile		;..and retry

	move.b	#'0',(a1)
	subq.l	#1,a1
	bra.s	sd_lsbump		;carry to next digit
sd_lsfile:
	pea	CREATE_MODE&EXCLUSIVE_LOCK
	move.l	d2,-(sp)
	clr.l	-(sp)			;into root dir
	bsr	LocateObj
	add.w	#12,sp
	tst.l	d0
	beq.s	sd_lswrite

	move.l	d0,a1
	bsr	CloseXLock		;if file name already used..
	bra.s	sd_lsname		;..try next #
sd_lswrite:
	move.l	NewObject(a4),d5
	beq.s	sd_lsnext

	addq.l	#1,SD_LOSTCHAINS(a5)
	add.l	d6,SD_LOSTCLUSTERS(a5)	;chain length in Clusters..
	move.l	d5,a1			;&XLock
	move.w	BlockShift(a4),d1
	add.w	ClusterShift(a4),d1
	lsl.l	d1,d6			;..and in Bytes
	move.l	d6,XL_MSDE+MSDE_FSize(a1)
	move.w	d4,XL_MSDE+MSDE_1L(a1)	;write..
	tst.w	FATType(a4)
	bpl.s	sd_lsclose

	swap	d4
	move.w	d4,XL_MSDE+MSDE_1H(a1)	;..chain start
	swap	d4
sd_lsclose:
	move.l	d5,a0
	add.w	#XL_MSDE,a0
	bsr	WriteMSDE
	move.l	d5,a1
	bsr	CloseXLock
sd_lsnext:
	addq.l	#1,d4
	cmp.l	d3,d4
	bcs.w	sd_lostsearch
sd_lsbreak:
	add.w	#20,sp
	move.w	#1,CheckComplete(a4)	;all phases completed

;- - all done! - - - - - - - - - - - - - - - - - - - - - - -

sd_abort:
	moveq.l	#-1,d0
	bsr	UpdateDisk
	lea	SD_ERRORS(a5),a1
	move.l	-(a1),d1
	add.l	-(a1),d1
	add.l	-(a1),d1
	add.l	-(a1),d1
	move.l	UIText+13*4(a4),a0
	move.l	d1,SD_ERRORS(a5)
	beq.s	sd_ready

	move.l	UIText+12*4(a4),a0
sd_ready:
	move.l	d1,-(sp)
	pea	SD_STRINGBUF(a5)
	move.l	a0,-(sp)
	bsr	SPrintF
	add.w	#12,sp
	lea	SD_STRINGBUF(a5),a0
	bsr	sd_text
	move.l	TimeRequest(a4),a1
	CALLEXEC WaitIO			;get back TimeRequest
	move.l	TimeRequest(a4),a1
	move.w	#TR_ADDREQUEST,IO_Command(a1)
	moveq.l	#3,d0
	move.l	d0,TR_Seconds(a1)	;wait 3 seconds
	clr.l	TR_Micros(a1)
	CALLEXEC DoIO
	move.l	TimeRequest(a4),a1
	move.b	#IOF_QUICK,IO_Flags(a1)	;protect against double WaitIO()
	move.b	#NT_FREEMSG,LN_Type(a1)	;AROS WaitIO() Remove()s a replied one
	move.l	SD_WINDOW(a5),d0
	beq.s	sd_freebuf

	move.l	d0,a0
	CALLINT	CloseWindow
sd_freebuf:
	move.l	d3,d0
	move.l	a3,a1
	CALLEXEC FreeMem
	move.l	SD_ERRORS(a5),d0
	bgt.s	sd_failed
	bsr	CheckWriteMedia
	bne.s	sd_nomem
	tst.l	ReadFailures(a4)
	bne.s	sd_nomem
	tst.w	CheckComplete(a4)
	beq.s	sd_nomem
	clr.w	ScanActive(a4)
	move.w	#1,FSInfoDirty(a4)
	or.w	#2,NewFlags(a4)	;publish the verified count on flush
	moveq.l	#TRUE,d0
	bra.s	sd_end
sd_nomem:
	moveq.l	#-1,d0		;incomplete, not a zero-error pass
sd_failed:
	clr.w	CheckComplete(a4)
sd_end:
	movem.l	(sp)+,d2-d7/a2-a3
	unlk	a5
	rts

;- - follow and analyze cluster chain  - - - - - - - - - - -
; d0 <- start cluster #
; d3 <- # clusters
; a3 <- &analyze buffer
; a5 <- &ScanDisk vars
; d0 -> chain length

sd_getchain:
	movem.l	d2/d4,-(sp)
	moveq.l	#0,d4			;chain length
	move.l	d0,d2			;Cluster #
	beq.s	sd_gcend		;no chain
sd_gcloop:
	tst.l	d0
	bmi.s	sd_gclast		;normal end
	beq.s	sd_gcadd		;open end

	moveq.l	#2,d1
	cmp.l	d1,d0
	bcs.s	sd_gccut		;outside..

	cmp.l	d3,d0
	bcc.s	sd_gccut		;..data area

	move.l	a3,a0
	add.l	d0,a0
	tst.b	(a0)
	bne.s	sd_gccut		;used twice

	moveq.l	#%1010,d1
	tst.l	d4
	bne.s	sd_gc1

	moveq.l	#%1110,d1
sd_gc1:	
	move.b	d1,(a0)
	addq.l	#1,d4
	move.l	d0,d2
	bsr	GetFATEntry
	bra.s	sd_gcloop
sd_gclast:
	tst.l	d4
	beq.s	sd_gcend
sd_gcstop:
	move.l	a3,a0
	add.l	d2,a0
	or.b	#%1011,(a0)
sd_gcend:
	add.l	d4,SD_DONE(a5)
	bsr	sd_bar			;update progress bar
	move.l	d4,d0
	movem.l	(sp)+,d2/d4
	rts

sd_gcadd:
	addq.l	#1,SD_OPENCHAINS(a5)
	subq.l	#1,FreeClusters(a4)
	addq.l	#1,d4
	bra.s	sd_gctail
sd_gccut:
	addq.l	#1,SD_VOIDLINKS(a5)
	tst.l	d4
	beq.s	sd_gcend
sd_gctail:
	move.l	d2,d0
	moveq.l	#-1,d1
	bsr	PutFATEntry
	bra.s	sd_gcstop

;- - open progress window  - - - - - - - - - - - - - - - - -
; a5 <- &ScanDisk vars
; d0 -> &Window or 0

OPW_FLAG1 = WFLG_DRAGBAR+WFLG_DEPTHGADGET+WFLG_CLOSEGADGET+WFLG_SMART_REFRESH
OPW_FLAGS = OPW_FLAG1+WFLG_ACTIVATE

OpenProgWindow:
	movem.l	d2-d6,-(sp)
	move.l	IntBase(a4),a6
	cmp.w	#36,LIB_Version(a6)
	bcs.w	opw_error		;needed for OpenWindowTagList() etc.

	moveq.l	#0,d6			;flags
	move.l	DosPacket(a4),d0
	beq.s	opw_default		;no order

	move.l	d0,a0
	move.l	DP_MsgPort(a0),a0
	moveq.l	#3,d0
	and.b	MP_Flags(a0),d0
	bne.s	opw_default		;unknown client

	move.l	MP_SigTask(a0),a0
	cmp.b	#NT_PROCESS,LN_Type(a0)
	bne.s	opw_default		;plain Task, no Process struct

	move.l	184(a0),d0		;&parent window
	beq.s	opw_default

	moveq.l	#-1,d1
	cmp.l	d0,d1
	beq.s	opw_default		;Process wants no DOS requesters

	move.l	d0,a0
	move.l	WIN_Screen(a0),d0
	bra.s	opw_screen
opw_default:
	moveq.l	#1,d6
	sub.l	a0,a0
	CALLINT	LockPubScreen
opw_screen:
	move.l	d0,d4
	beq.w	opw_error

	move.l	d0,a0			;&Screen
	lea	SCR_RastPort(a0),a1
	move.l	sp,d5
	clr.l	-(sp)			;TAG_DONE
	move.l	#OPW_FLAGS,-(sp)
	move.l	#WA_Flags,-(sp)
	move.l	#IDCMP_CLOSEWINDOW+IDCMP_VANILLAKEY,-(sp)
	move.l	#WA_IDCMP,-(sp)
	moveq.l	#1,d3
	add.b	SCR_WBorTop(a0),d3
	add.b	SCR_WBorBottom(a0),d3
	add.w	RP_TxHeight(a1),d3
	moveq.l	#5,d0
	mulu.w	RP_TxHeight(a1),d0
	add.l	d0,d3
	move.l	d3,-(sp)
	move.l	#WA_Height,-(sp)
	moveq.l	#80,d2
	lsl.l	#2,d2
	move.l	d2,-(sp)
	move.l	#WA_Width,-(sp)
	moveq.l	#0,d0
	move.w	SCR_Height(a0),d0
	sub.w	d3,d0
	lsr.w	#1,d0
	move.l	d0,-(sp)
	move.l	#WA_Top,-(sp)
	move.w	SCR_Width(a0),d0
	sub.w	d2,d0
	lsr.w	#1,d0
	move.l	d0,-(sp)
	move.l	#WA_Left,-(sp)
	move.l	a0,-(sp)
	move.l	#WA_CustomScreen,-(sp)
	lea	SD_TITLE(a5),a1
	move.l	a1,-(sp)
	move.l	DeviceNode(a4),a0
	move.l	DOL_Name(a0),d0
	lsl.l	#2,d0
	addq.l	#1,d0
	move.l	d0,a0
	bsr	StrCopy
	lea	opw_minus(pc),a0
	bsr	StrCopy
	move.l	UIText+4*15(a4),a0
	bsr	StrCopy
	move.l	#WA_Title,-(sp)
	sub.l	a0,a0
	move.l	sp,a1
	CALLINT	OpenWindowTagList
	move.l	d0,d2			;&Window
	move.l	d5,sp
	tst.w	d6
	beq.s	opw_1

	sub.l	a0,a0
	move.l	d4,a1
	CALLINT	UnlockPubScreen
opw_1:
	move.l	d2,d0
opw_end:
	movem.l	(sp)+,d2-d6
	rts

opw_error:
	moveq.l	#0,d0
	bra.s	opw_end

opw_minus:
	dc.b	": - ",0
	even

;- - init progress gfx - - - - - - - - - - - - - - - - - - -

sd_initwingfx:
	movem.l	d2-d4,-(sp)
	clr.l	SD_LASTQUAL(a5)
	move.l	SD_WINDOW(a5),d0
	beq.w	sdiwg_end		;no window

	move.l	d0,a0
	move.l	WIN_RastPort(a0),a1
	move.l	WIN_Screen(a0),a0
	move.l	SCR_RastPort+RP_Font(a0),d0
	beq.s	sdiwg_1

	move.l	d0,a0
	CALLGRAF SetFont
sdiwg_1:
	move.l	SD_WINDOW(a5),a0
	move.l	WIN_RastPort(a0),a1
	move.l	a1,SD_RASTPORT(a5)
	moveq.l	#10,d0
	add.b	WIN_BorderLeft(a0),d0
	move.w	d0,SD_TEXTX(a5)
	move.w	d0,SD_BARX(a5)
	moveq.l	#-10,d1
	sub.b	WIN_BorderRight(a0),d1
	sub.w	d0,d1
	add.w	WIN_Width(a0),d1
	move.w	d1,SD_TEXTWIDTH(a5)
	move.w	d1,SD_BARWIDTH(a5)
	move.w	RP_TxHeight(a1),d1
	move.w	d1,SD_TEXTHEIGHT(a5)
	move.w	d1,SD_BARHEIGHT(a5)
	moveq.l	#0,d0
	move.b	WIN_BorderTop(a0),d0
	add.w	d1,d0
	move.w	d0,SD_TEXTY(a5)
	lsl.w	#1,d1
	add.w	d1,d0
	move.w	d0,SD_BARY(a5)
	clr.w	SD_BARPOS(a5)
	moveq.l	#0,d2
	move.w	#$0101,d4
	move.l	WIN_Screen(a0),a0
	CALLINT	GetScreenDrawInfo
	tst.l	d0
	beq.s	sdiwg_2

	move.l	d0,a0			;&DrawInfo
	move.l	DRI_Pens(a0),a1
	move.b	SHINEPEN(a1),d2
	lsl.w	#8,d2
	move.b	SHADOWPEN(a1),d2
	swap	d2
	move.b	FILLTEXTPEN+1(a1),d2
	lsl.w	#8,d2
	move.b	BACKGROUNDPEN+1(a1),d2
	move.b	FILLPEN+1(a1),d4
	lsl.w	#8,d4
	move.b	TEXTPEN+1(a1),d4
	move.l	SD_WINDOW(a5),a0
	move.l	WIN_Screen(a0),a0
	CALLSAME FreeScreenDrawInfo
sdiwg_2:
	move.l	d2,SD_C3(a5)
	move.w	d4,SD_C4(a5)
sdiwg_end:
	movem.l	(sp)+,d2-d4
	rts

;- - print UI Text - - - - - - - - - - - - - - - - - - - - -
; a0 <- &Text
; a5 <- &ScanDisk vars

sd_text:
	tst.l	SD_WINDOW(a5)
	beq.s	sdt_end

	movem.l	d2-d4/a2,-(sp)
	move.l	a0,d4			;&Text
	move.l	SD_RASTPORT(a5),a2
	move.l	a2,a1
	moveq.l	#0,d0
	move.b	SD_C0(a5),d0
	CALLGRAF SetAPen
	lea	SD_TEXTX(a5),a0
	move.w	(a0)+,d0
	move.w	(a0)+,d1
	move.w	d0,d2
	add.w	(a0)+,d2
	subq.w	#1,d2
	move.w	d1,d3
	add.w	(a0),d3
	subq.w	#1,d3
	move.l	a2,a1
	CALLSAME RectFill
	move.l	a2,a1
	moveq.l	#0,d0
	move.b	SD_C1(a5),d0
	CALLSAME SetAPen
	move.l	a2,a1
	move.w	SD_TEXTX(a5),d0
	move.w	SD_TEXTY(a5),d1
	add.w	RP_TxBaseline(a1),d1
	CALLSAME Move
	move.l	a2,a1
	move.l	d4,a0
	bsr	StrLen
	CALLSAME Text
	movem.l	(sp)+,d2-d4/a2
sdt_end:
	rts

;- - progress bar  - - - - - - - - - - - - - - - - - - - - -
; a5 <- &ScanDisk vars

sd_bar:
	movem.l	d2-d3,-(sp)
	tst.l	SD_WINDOW(a5)
	beq.w	sdb_end

	moveq.l	#0,d0
	move.w	SD_BARWIDTH(a5),d0
	move.l	SD_DONE(a5),d1
	UMUL32
	move.l	SD_CLUSTERS(a5),d1
	UDIVMOD32
	move.w	d0,d2
	move.w	SD_BARPOS(a5),d0
	cmp.w	d0,d2
	beq.w	sdb_end			;nothing to do

	move.l	SD_RASTPORT(a5),a1
	moveq.l	#0,d0
	move.b	SD_C4(a5),d0
	CALLGRAF SetAPen
	move.w	SD_BARPOS(a5),d0
	move.w	d2,SD_BARPOS(a5)
	move.w	SD_BARX(a5),d1
	add.w	d1,d0
	add.w	d1,d2
	subq.w	#1,d2
	move.w	SD_BARY(a5),d1
	move.w	d1,d3
	add.w	SD_BARHEIGHT(a5),d3
	subq.w	#1,d3
	move.l	SD_RASTPORT(a5),a1
	CALLSAME RectFill
	move.l	SD_WINDOW(a5),a0
	move.l	WIN_UserPort(a0),d2
	beq.s	sdb_end			;no message port
sdb_msg:
	move.l	d2,a0
	CALLEXEC GetMsg
	tst.l	d0
	beq.s	sdb_end			;no messages

	move.l	d0,a1			;&IntuiMessage
	move.w	IM_Qualifier(a1),d0
	move.w	d0,SD_LASTQUAL(a5)
	moveq.l	#KEY_ESC,d0
	move.l	IM_Class(a1),d1
	cmp.l	#IDCMP_CLOSEWINDOW,d1
	beq.s	sdb_key

	cmp.l	#IDCMP_VANILLAKEY,IM_Class(a1)
	bne.s	sdb_reply

	move.w	IM_Code(a1),d0
sdb_key:
	move.w	d0,SD_LASTKEY(a5)	;remember user keypresses
sdb_reply:
	CALLEXEC ReplyMsg
	bra.s	sdb_msg
sdb_end:
	movem.l	(sp)+,d2-d3
	rts

;--- make new dir ------------------------------------------
; <- struct XLock *BaseDir, BPTR_BSTR Name;
; -> struct XLock *NewDir or 0;

MakeDir:
	link.w	a5,#0
	move.l	a2,-(sp)
	pea	CREATE_MODE&SHARED_LOCK
	move.l	12(a5),-(sp)
	move.l	8(a5),-(sp)
	bsr	LocateObj
	add.w	#12,sp
	move.l	d0,a2
	tst.l	d0
	bne.s	md_close

	move.l	NewObject(a4),a2
	move.l	a2,d0
	bne.s	md_init

	cmp.w	#202,ErrorNum(a4)	;"in use"..
	beq.s	md_exists
	bra.s	md_end
md_init:
	move.l	a2,-(sp)
	bsr	ExtendDir		;init new dir
	addq.w	#4,sp
	tst.l	d0
	beq.s	md_delete

	move.b	#$30,XL_MSDE+MSDE_Flags(a2)
	cmp.w	#-2,FATType(a4)
	bne	md_attr
	move.b	#$10,XL_MSDE+MSDE_Flags(a2)
md_attr:
	lea	XL_MSDE(a2),a0
	bsr	WriteMSDE
	tst.l	d0
	beq.s	md_delete
md_end:
	move.l	a2,d0
	move.l	(sp)+,a2
	unlk	a5
	rts

md_close:
	move.l	a2,a1
	bsr	CloseXLock
	sub.l	a2,a2
md_exists:
	move.w	#203,ErrorNum(a4)	;..also means "exists already"
	bra.s	md_end

md_delete:
	move.l	a2,a1
	bsr	CloseXLock
	sub.l	a2,a2
	move.l	12(a5),-(sp)
	move.l	8(a5),-(sp)
	bsr	DeleteObj
	addq.l	#8,sp
	bra.s	md_end

;--- move and/or rename object -----------------------------
; <- struct XLock *OldBaseDir, BPTR_BSTR OldName,
;    struct XLock *NewBaseDir, BPTR_BSTR NewName;
; -> BOOL ok;

ROB_RESULT	= -4

RenameObj:
	link.w	a5,#ROB_RESULT
	movem.l	d2/a2-a3,-(sp)
	clr.l	ROB_RESULT(a5)		;"FALSE"

	pea	(SHARED_LOCK).w
	move.l	12(a5),-(sp)
	move.l	8(a5),-(sp)
	bsr	LocateObj
	add.w	#12,sp
	move.l	d0,a2
	tst.l	d0
	beq.w	rob_end			;source not found

	tst.l	XL_Parent(a2)
	beq.w	rob_freesrc		;the root stays here!!

	cmp.w	#-2,FATType(a4)
	bne	rob_target
	lea	XL_MSDE(a2),a0
	bsr	ExGetExtras
	tst.l	d0
	bmi	rob_freesrc
	move.w	d0,ExCarryNum(a4)	;the new exFAT set takes them over
rob_target:
	move.l	a2,-(sp)		;if target = source,..
	pea	FORCE_MODE&SHARED_LOCK	;..enforce creating..
	move.l	20(a5),-(sp)
	move.l	16(a5),-(sp)
	bsr	LocateObj		;..a new entry
	add.w	#16,sp
	clr.w	ExCarryNum(a4)
	move.l	d0,a3
	tst.l	d0
	beq.s	rob_create

	move.w	#203,ErrorNum(a4)	;"target already exists"
	bra.w	rob_freedest

rob_create:
	move.l	NewObject(a4),d0
	beq.w	rob_freesrc		;target not allocated

	move.l	d0,a3			;&new target
rob_ploop:
	move.l	d0,a0
	move.l	XL_Parent(a0),d0	;dont move target into any of the..
	beq.s	rob_copyback

	cmp.l	a2,d0			;..sources parents!!!
	bne.s	rob_ploop

	move.w	#202,d2			;move dir into self?!
	bra.s	rob_undo

rob_copyback:
	bset	#5,XL_MSDE+MSDE_Flags(a2) ;clear archive bit
	lea	XL_MSDE+MSDE_Flags(a2),a0
	lea	XL_MSDE+MSDE_Flags(a3),a1
	moveq.l	#MSDE_Sizeof-MSDE_Flags-1,d0
rob_values:
	move.b	(a0)+,(a1)+		;cluster chain, size, dates
	dbf	d0,rob_values
	cmp.w	#-2,FATType(a4)
	bne.s	rob_complete
	move.l	XL_MSDE+XMSDE_MMilSecs(a2),XL_MSDE+XMSDE_MMilSecs(a3)
	move.l	XL_MSDE+XMSDE_SizeHi(a2),XL_MSDE+XMSDE_SizeHi(a3)
	move.l	XL_MSDE+XMSDE_VDLHi(a2),XL_MSDE+XMSDE_VDLHi(a3)
	move.l	XL_MSDE+XMSDE_VDL(a2),XL_MSDE+XMSDE_VDL(a3)
rob_complete:
	lea	XL_MSDE(a3),a0
	bsr	WriteMSDE		;complete before the old one goes
	tst.l	d0
	beq.s	rob_unread
	btst	#4,XL_MSDE+MSDE_Flags(a2)
	beq.s	rob_delete
	move.l	a2,a0			;its back link must be readable
	bsr	FirstCluster
	bsr	Cluster2Block
	bsr	ReadDirBlock
	tst.l	d0
	beq.s	rob_unread
rob_delete:
	move.l	a2,a0
	bsr	DeleteXLock		;delete old object
	tst.l	d0
	bne.s	rob_moved
rob_unread:
	move.w	#225,d2
rob_undo:
	move.l	a3,a0			;never leave two entries..
	bsr	DeleteXLock
	move.w	d2,ErrorNum(a4)
	tst.l	d0
	bne.w	rob_freedest
	bsr	LatchWriteFault		;..on the disk
	bra.w	rob_freedest

rob_moved:
	lea	XL_MSDE(a3),a0
	lea	XL_MSDE(a2),a1
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	move.w	(a0)+,(a1)+
	move.b	(a0)+,(a1)+		;copy new values: standard name,..

	lea	XL_Key(a3),a0
	lea	XL_Key(a2),a1
	move.w	#XL_Sizeof-XL_Key,d0	;too large for moveq
	cmp.w	#-2,FATType(a4)
	beq	rob_xcopy
rob_cbloop:
	move.l	(a0)+,(a1)+		;..position pointer, full name
	subq.w	#4,d0
	bgt.s	rob_cbloop
	bra	rob_hi
rob_xcopy:
	move.l	XL_MSDE+XMSDE_Owner(a2),-(sp)
	move.l	XL_MSDE+XMSDE_Prot(a2),-(sp)
	move.l	XL_MSDE+XMSDE_MMilSecs(a2),-(sp)
	move.l	XL_MSDE+XMSDE_SizeHi(a2),-(sp)
	move.l	XL_MSDE+XMSDE_VDLHi(a2),-(sp)
	move.l	XL_MSDE+XMSDE_VDL(a2),-(sp)
	move.l	XL_FilePosHi(a2),-(sp)
rob_xloop:
	move.l	(a0)+,(a1)+
	subq.w	#4,d0
	bgt.s	rob_xloop
	move.l	(sp)+,XL_FilePosHi(a2)	;the file keeps its size, position,..
	move.l	(sp)+,XL_MSDE+XMSDE_VDL(a2) ;..valid data length..
	move.l	(sp)+,XL_MSDE+XMSDE_VDLHi(a2)
	move.l	(sp)+,XL_MSDE+XMSDE_SizeHi(a2)
	move.l	(sp)+,XL_MSDE+XMSDE_MMilSecs(a2) ;..change time..
	move.l	(sp)+,XL_MSDE+XMSDE_Prot(a2) ;..and what its own entries hold
	move.l	(sp)+,XL_MSDE+XMSDE_Owner(a2)
rob_hi:

	move.l	XL_Parent(a2),d0
	cmp.l	XL_Parent(a3),d0
	beq.s	rob_write		;rename only. no move

	move.l	d0,a1
	bsr	CloseXLock
	move.l	XL_Parent(a3),XL_Parent(a2) ;change parent dir
	clr.l	XL_Parent(a3)
	btst	#4,XL_MSDE+MSDE_Flags(a2)
	beq.s	rob_write		;move file

	move.l	a2,a0
	bsr	FirstCluster
	bsr	Cluster2Block
	bsr	ReadDirBlock		;in 1st block of..
	move.l	d0,d2			;..dir to be moved..
	beq.s	rob_write

	move.l	d2,a1
	cmp.w	#"..",MSDE_Sizeof(a1)	;..adjust the internal back link..
	bne.s	rob_closeblock

	bsr	BlockChanged
	move.l	XL_Parent(a2),a0	;..to parent..
	add.w	#XL_MSDE+MSDE_unused1,a0
	move.l	d2,a1
	add.w	#MSDE_Sizeof+MSDE_unused1,a1
	bsr	R2CopyMSDE		;..dir
rob_closeblock:

rob_write:
	tst.w	WriteFault(a4)
	bne.s	rob_freedest
	moveq.l	#TRUE,d0
	move.l	d0,ROB_RESULT(a5)

rob_freedest:
	move.l	a3,a1
	bsr	CloseXLock
rob_freesrc:
	move.l	a2,a1
	bsr	CloseXLock
rob_end:
	move.l	ROB_RESULT(a5),d0
	movem.l	(sp)+,d2/a2-a3
	unlk	a5
	rts

;*** user communication ************************************
;--- report error ------------------------------------------
; <- LONG cmd<<16+error_code, char *format, ULONG block_number;
; -> 0 (abort), 1 (repeat);

DREQ_BUF	= -80
DREQ_POSTEXT	= DREQ_BUF-IT_Sizeof
DREQ_NEGTEXT	= DREQ_POSTEXT-IT_Sizeof
DREQ_TEXT1	= DREQ_NEGTEXT-IT_Sizeof
DREQ_TEXT2	= DREQ_TEXT1-IT_Sizeof

DoRequest:
	link.w	a5,#DREQ_TEXT2
	move.l	a2,-(sp)
	sub.l	a2,a2			;default: no parent window
;-- single-task handler: an open requester blocks the packet loop.
;   Never requester once ACTION_DIE is latched or already queued on
;   the port (teardown must not stall, and follow-up errors during
;   it - e.g. the CloseDisk flush - must stay silent), or when the
;   mount is configured quiet ("q" option).
	tst.w	PleaseUnmount(a4)
	bne.w	dreq_abort
	bsr	_sreq_diepend		;DIE waiting? -> no new UI either
	tst.l	d0
	bne.w	dreq_abort
	btst	#4,CmdFlags(a4)		;word bit 12 = quiet
	bne.w	dreq_abort
	move.l	DosPacket(a4),d0
	beq.s	dreq_case		;no order

	move.l	d0,a0
	move.l	DP_MsgPort(a0),a0
	moveq.l	#3,d0
	and.b	MP_Flags(a0),d0
	bne.s	dreq_case		;unknown client

	move.l	MP_SigTask(a0),a0
	cmp.b	#NT_PROCESS,LN_Type(a0)
	bne.s	dreq_case		;plain Task, no Process struct

	move.l	184(a0),a2		;&parent window
	moveq.l	#-1,d0
	cmp.l	d0,a2
	beq.w	dreq_abort		;Process wants no DOS requesters
dreq_case:
	move.l	8(a5),d0
	cmp.b	#TDERR_DISKCHANGED,d0
	bne.s	dreq_readerr

	cmp.b	#2,NoRequest(a4)	;disk recognition: drive still empty
	bcc.w	dreq_abort		;(scsi.device 43.35 bug)

	pea	LastVolName(a4)
	pea	DREQ_BUF(a5)
	move.l	UIText+3*4(a4),-(sp)
	bsr	SPrintF			;"please reinsert disk"
	add.w	#12,sp
	bra.s	dreq_req

dreq_readerr:
	tst.b	NoRequest(a4)		;during disk recognition..
	bne.w	dreq_abort		;..dont report read errors

	move.l	16(a5),-(sp)
	EXTBL	d0
	move.l	d0,-(sp)
	move.l	DeviceNode(a4),a0
	move.l	DOL_Name(a0),d1
	lsl.l	#2,d1
	addq.l	#1,d1
	move.l	d1,-(sp)
	pea	DREQ_BUF(a5)
	move.l	12(a5),-(sp)
	bsr	SPrintF			;"read error"
	add.w	#20,sp

dreq_req:
	lea	DREQ_BUF(a5),a0
	move.l	a0,DREQ_TEXT1+IT_String(a5)
	moveq.l	#0,d1
dreq_rl:
	moveq.l	#-LF-1,d0		;at first newline..
	add.b	(a0)+,d0
	bcs.s	dreq_rl

	addq.b	#1,d0
	bne.s	dreq_r1

	move.l	a0,d1
	clr.b	-(a0)			;..split
dreq_r1:
	move.l	d1,DREQ_TEXT2+IT_String(a5)
	move.l	UIText(a4),DREQ_NEGTEXT+IT_String(a5)
	move.l	UIText+2*4(a4),DREQ_POSTEXT+IT_String(a5)
	lea	DREQ_TEXT2(a5),a1
	moveq.l	#4,d1
	ZCLRL_INIT d0
dreq_r2:
	move.l	#$00010100,(a1)+
	addq.l	#4,a1
	ZCLRL	(a1)+,d0
	addq.l	#4,a1
	ZCLRL	(a1)+,d0
	subq.w	#1,d1
	bgt.s	dreq_r2

	lea	DREQ_TEXT2(a5),a0
	move.l	a0,DREQ_TEXT1+IT_Next(a5)
	move.l	#6<<16+3,d0
	move.l	d0,DREQ_POSTEXT+IT_X(a5)
	move.l	d0,DREQ_NEGTEXT+IT_X(a5)
	move.l	#16<<16+5,DREQ_TEXT1+IT_X(a5)
	move.l	#16<<16+15,DREQ_TEXT2+IT_X(a5)

dreq_repeat:
	pea	64.w			;height
	pea	320.w			;width
	clr.l	-(sp)
	clr.l	-(sp)
	pea	DREQ_NEGTEXT(a5)
	pea	DREQ_POSTEXT(a5)
	pea	DREQ_TEXT1(a5)		;&request text
	move.l	a2,-(sp)		;&parent window
	bsr	_SysRequest		;interruptible: DIE cancels, change retries
	add.w	#32,sp
	cmp.b	#TDERR_DISKCHANGED,8+3(a5)
	bne.s	dreq_end		;"normal" read error

	tst.l	d0
	beq.s	dreq_end		;user took "abort"

	bsr	DiskStatus
	tst.w	d0
	beq.s	dreq_repeat		;disk still not inserted

	move.l	d0,-(sp)
	bsr	DiskClear
	bsr	DiskChangeNum
	clr.w	DiskChanged(a4)
	move.l	(sp)+,d0
dreq_end:
	move.l	(sp)+,a2
	unlk	a5
	rts

dreq_abort:
	moveq.l	#0,d0			;if requester cannot be displayed..
	bra.s	dreq_end		;..assume "abort"

;--- check whether TD64 is needed and available ------------
; d0 <- Block #
; d0 -> BOOL ok

Test64:
	cmp.l	#1<<(32-9),d0
	bcs.s	t64_ok			;within 4Gbyte

	btst	#1,CmdFlags+1(a4)
	bne.s	t64_set			;TD64 commands available or..

	or.w	#4,CmdFlags(a4)		;..fall back to direct SCSI
t64_ok:
	moveq.l	#-1,d0			;"OK"
	rts

t64_set:
	move.l	#NSCMD_TD_READ64<<16+NSCMD_TD_WRITE64,ReadCmd(a4)
	bra.s	t64_ok

;*** date conversion ***************************************
;--- MS-DOS date -> AmigaDOS date --------------------------
; d0 <- MS_time<<16+MS_date
; a1 <- &DateStamp

Date2Dos:
	movem.l	d2-d3,-(sp)
	move.l	d0,d3

	swap	d0			;MS time hours<<11+minutes<<5+seconds/2
	moveq.l	#$1f,d1
	and.w	d0,d1			;seconds/2
	mulu.w	#2*50,d1
	move.l	d1,DS_Ticks(a1)
	rol.w	#5,d0
	moveq.l	#$1f,d1
	and.w	d0,d1			;hours
	mulu.w	#60,d1
	rol.w	#6,d0
	and.w	#$3f,d0			;minutes
	add.w	d0,d1
	move.l	d1,DS_Mins(a1)

	moveq.l	#0,d1
	move.w	d3,d1			;MS date (year-1980)<<9+month<<5+day
	lsr.w	#5,d1
	moveq.l	#$f,d0
	and.w	d1,d0			;month 1..12
	add.w	#9,d0
	divu.w	#12,d0
	lsr.w	#4,d1
	add.w	#1980-1,d1
	add.w	d0,d1			;the march year
	swap	d0			;the month (0 = march .. 11 = february)
	mulu.w	#306,d0
	addq.w	#5,d0
	divu.w	#10,d0			;total days of previous months
	moveq.l	#$1f,d2
	and.w	d3,d2
	add.w	d2,d0			;days since march 1st + 1 ..
	ext.l	d0
	move.w	d1,d2
	mulu.w	#365,d2
	add.l	d2,d0			;..+ 365 days per year..
	lsr.l	#2,d1
	add.l	d1,d0			;..+ 1 leap day every 4 years..
	divu.w	#25,d1
	ext.l	d1
	sub.l	d1,d0			;..- 1 leap day every 100 years..
	lsr.l	#2,d1
	add.l	d1,d0			;..+ 1 leap day every 400 years..
	sub.l	#722391,d0		;..- (jan 1st, 1978 - march 1st, 0000) - 1
	move.l	d0,DS_Days(a1)

	movem.l	(sp)+,d2-d3
	rts

;--- AmigaDOS date -> MS date ------------------------------
; <- struct DateStamp *source;
; -> MS_date << 16 + MS_time

Date2MS:
	movem.l	d2-d3,-(sp)
	move.l	12(sp),a0		;&source

	move.l	(a0),d2			;DS_Days: days since jan 1st, 1978
	add.l	#722390,d2		;days since march 1st, 0000

	move.l	d2,d0
	addq.l	#1,d0
	move.l	#400*365+100-4+1,d1	;remove leap days:
	UDIVMOD32
	move.l	d2,d1
	sub.l	d0,d1			;-1 every 400 years
	move.l	d1,d0
	divu.w	#100*365+25-1,d0
	ext.l	d0
	add.l	d0,d1			;+1 every 100 years
	move.l	d1,d0
	addq.l	#1,d0
	divu.w	#4*365+1,d0
	ext.l	d0
	sub.l	d0,d1			;-1 every 4 years
	divu.w	#365,d1
	move.w	d1,d3			;the march year

	move.w	d1,d0
	mulu.w	#365,d0
	sub.l	d0,d2
	lsr.w	#2,d1
	ext.l	d1
	sub.l	d1,d2
	divu.w	#25,d1
	ext.l	d1
	add.l	d1,d2
	lsr.w	#2,d1
	sub.l	d1,d2			;days since march 1st

	divu.w	#153,d2			;cycle: every 5 months have 153 days
	move.w	d2,d0
	lsl.w	#2,d0
	add.w	d2,d0
	clr.w	d2
	swap	d2
	lsl.w	#1,d2
	divu.w	#61,d2			;average month length 30.5 days
	add.w	d0,d2			;the month (0 = march .. 11 = february)
	addq.w	#3,d2			;march = 3
	cmp.w	#13,d2
	bcs.s	upd_1

	sub.w	#12,d2			;january + february..
	addq.w	#1,d3			;..belong to next calendar year
upd_1:
	sub.w	#1980,d3
	bmi.s	d2ms_early		;FAT dates start in 1980
	cmp.w	#127,d3
	bhi.s	d2ms_late		;..and end in 2107
	moveq.l	#$7f,d0
	and.w	d3,d0
	ror.w	#7,d0			;(year-1980)<<9..
	rol.w	#5,d2
	or.w	d2,d0			;..+ month<<5..
	swap	d2
	lsr.w	#1,d2
	addq.w	#1,d2			;day of month 1..31
	or.w	d2,d0			;..+ day = MS_date

	move.l	DS_Mins(a0),d2
	divu.w	#60,d2
	move.w	d2,d1
	ror.w	#5,d1			;hour<<11..
	swap	d2
	rol.w	#5,d2
	or.w	d2,d1			;..+ minute<<5..
	move.l	DS_Ticks(a0),d2
	divu.w	#2*50,d2
	or.w	d2,d1			;..+ second/2 = MS_time

	swap	d0
	move.w	d1,d0
d2ms_end:
	movem.l	(sp)+,d2-d3
	rts
d2ms_early:
	move.l	#$00210000,d0		;1 January 1980, 00:00:00
	bra.s	d2ms_end
d2ms_late:
	move.l	#$ff9fbf7d,d0		;31 December 2107, 23:59:58
	bra.s	d2ms_end

;*** string ops ********************************************
;--- copy string -------------------------------------------
; a0 <-  &source
; a1 <-> &dest

StrCopy:
	move.b	(a0)+,(a1)+
	bne.s	StrCopy

	subq.l	#1,a1
	rts

;--- get string lenth --------------------------------------
; a0 <- &String
; d0 -> length

StrLen:
	move.l	a0,d0
sl_loop:
	tst.b	(a0)+
	bne.s	sl_loop

	exg.l	d0,a0
	sub.l	a0,d0
	subq.l	#1,d0			;dont count termination
	rts

;--- string print formatted --------------------------------
; <- char *Format, char *target, ...

SPrintF:
	movem.l	d2/a2,-(sp)
	lea	12(sp),a2
	move.l	(a2)+,a0		;&format string
	move.l	(a2)+,a1		;&target
spf_start:
	moveq.l	#0,d2
spf_loop:
	move.b	(a0)+,d0
	beq.s	spf_end

	moveq.l	#-'%',d1
	add.b	d0,d1
	beq.s	spf_percent

	sub.b	#$5c-$25,d1		;"\"-"%
	beq.s	spf_backslash

	subq.b	#"d"-$5c,d1
	beq.s	spf_d

	subq.b	#"l"-"d",d1
	beq.s	spf_l

	subq.b	#"n"-"l",d1
	beq.s	spf_n

	subq.b	#"s"-"n",d1
	beq.s	spf_s

	subq.b	#"u"-"s",d1
	beq.s	spf_u
spf_write:
	move.b	d0,(a1)+
	bra.s	spf_start
spf_end:
	clr.b	(a1)
	movem.l	(sp)+,d2/a2
	rts

;- - format identifier - - - - - - - - - - - - - - - - - - -

spf_percent:
	tst.b	d2
	bmi.s	spf_write

	moveq.l	#-128,d2
	bra.s	spf_loop

;- - special char  - - - - - - - - - - - - - - - - - - - - -

spf_backslash:
	btst	#5,d2
	bne.s	spf_write

	moveq.l	#$20,d2
	bra.s	spf_loop

;- - signed decimal  - - - - - - - - - - - - - - - - - - - -

spf_d:
	tst.b	d2
	bpl.s	spf_write

	lsl.b	#1,d2
	bpl.s	spf_d1

	move.l	(a2)+,d0
	bra.s	spf_d2
spf_d1:
	move.w	(a2)+,d0
	ext.l	d0
spf_d2:
	tst.l	d0
	bpl.s	spf_n2s

	move.b	#'-',(a1)+
	neg.l	d0
spf_n2s:
	bsr	Num2Str
	bra.s	spf_start

;- - longword  - - - - - - - - - - - - - - - - - - - - - - -

spf_l:
	tst.b	d2
	bpl.s	spf_write

	moveq.l	#-64,d2
	bra.s	spf_loop

;- - newline - - - - - - - - - - - - - - - - - - - - - - - -

spf_n:
	btst	#5,d2
	beq.s	spf_write

	moveq.l	#LF,d0
	bra.s	spf_write

;- - string  - - - - - - - - - - - - - - - - - - - - - - - -

spf_s:
	tst.b	d2
	bpl.s	spf_write

	move.l	(a2)+,d1
	beq.s	spf_start

	move.l	a0,-(sp)
	move.l	d1,a0
	bsr	StrCopy
	move.l	(sp)+,a0
	bra.w	spf_start

;- - unsigned decimal  - - - - - - - - - - - - - - - - - - -

spf_u:
	tst.b	d2
	bpl.s	spf_write

	lsl.b	#1,d2
	bpl.s	spf_u1

	move.l	(a2)+,d0
	bra.s	spf_n2s
spf_u1:
	moveq.l	#0,d0
	move.w	(a2)+,d0
	bra.s	spf_n2s

;--- integer -> String -------------------------------------
; d0 <-  longword
; a1 <-> &string buffer

Num2Str:
	movem.l	d0-d2/a0,-(sp)
	move.l	a1,a0		;remember buffer start
n2s_loop1:
	moveq.l	#10,d1
	UDIVMOD32
	or.b	#'0',d1
	move.b	d1,(a1)+	;append digit
	tst.l	d0
	bne.s	n2s_loop1

	move.l	a1,d2		;remember buffer end
	move.l	a1,d1
	sub.l	a0,d1		;digit count
	asr.w	#1,d1
	beq.s	n2s_end		;just 1 digit
n2s_loop2:
	move.b	-(a1),d0
	move.b	(a0),(a1)
	move.b	d0,(a0)+
	subq.w	#1,d1
	bne.s	n2s_loop2	;reverse order of digits
n2s_end:
	move.l	d2,a1
	clr.b	(a1)		;string termination
	movem.l	(sp)+,d0-d2/a0
	rts

;*** longword math (68000 fallbacks; 020+ inlines via macros) ***
	ifnd	__68020__
; d0 *= d1

UMul32:
	movem.l	d1-d3,-(sp)
	move.w	d1,d2
	mulu.w	d0,d2
	move.l	d1,d3
	swap	d3
	mulu.w	d0,d3
	swap	d3
	clr.w	d3
	add.l	d3,d2
	swap	d0
	mulu.w	d1,d0
	swap	d0
	clr.w	d0
	add.l	d2,d0
	movem.l	(sp)+,d1-d3
	rts

;d0 /= d1, d1 = d0 mod d1

UDivMod32:
	movem.l	d2/d3,-(sp)
	swap	d1
	tst.w	d1
	bne.s	udm32_long		;Divisor > $ffff

	swap	d1
	move.w	d1,d3
	move.w	d0,d2
	clr.w	d0
	swap	d0
	divu.w	d3,d0
	move.l	d0,d1
	swap	d0
	move.w	d2,d1
	divu.w	d3,d1
	move.w	d1,d0
	clr.w	d1
	swap	d1
	movem.l	(sp)+,d2/d3
	rts

udm32_long:
	swap	d1
	move.l	d1,d3
	move.l	d0,d1
	clr.w	d1
	swap	d1
	swap	d0
	clr.w	d0
	moveq.l	#15,d2
udm32_loop:
	add.l	d0,d0
	addx.l	d1,d1
	cmp.l	d1,d3
	bhi.s	udm32_next

	sub.l	d3,d1
	addq.w	#1,d0
udm32_next:
	dbf	d2,udm32_loop

	movem.l	(sp)+,d2/d3
	rts

;--- dual logarithm ----------------------------------------
; d0 -> ld(d0)

Log2:
	move.l	d1,-(sp)
	moveq.l	#-1,d1
lg2_loop:
	addq.l	#1,d1
	lsr.l	#1,d0
	bne.s	lg2_loop

	move.l	d1,d0
	move.l	(sp)+,d1
	rts

	endif	;__68020__

;*** from dos.library **************************************

_DateStamp
	move.l	4(sp),d1
	move.l	DosBase(a4),a6
	jmp	-$00c0(a6)

;*** Exec supplements **************************************
;--- empty list --------------------------------------------
; a0 <- &Liste

InitList:
	move.l	a0,(a0)
	addq.l	#4,(a0)
	clr.l	4(a0)
	move.l	a0,8(a0)
	rts

;--- add Node at list top ----------------------------------
; a0 <- &Liste
; a1 <- &node

MyAddHead:
	move.l	(a0),(a1)		;link..
	move.l	a1,(a0)			;..fore
	move.l	a0,4(a1)		;link..
	move.l	(a1),a0			;&successor
	move.l	a1,4(a0)		;..back
	rts

;--- add Node at list end ----------------------------------
; a0 <- &Liste
; a1 <- &node

MyAddTail:
	addq.l	#4,a0			;&LH_Tail
	move.l	4(a0),d0		;last node
	move.l	a1,4(a0)
	move.l	a0,(a1)
	move.l	d0,4(a1)
	move.l	d0,a0
	move.l	a1,(a0)
	rts

;--- remove Node from list ---------------------------------
; a1 <- &node

MyRemove:
	move.l	(a1)+,a0		;&successor
	move.l	(a1),a1			;&predictor
	move.l	a0,(a1)			;link fore..
	move.l	a1,4(a0)		;..and back
	rts

;--- new MsgPort -------------------------------------------
; -> struct MsgPort *port or 0

AllocMsgPort:
	movem.l	d2-d3/a6,-(sp)
	moveq.l	#0,d2
	moveq.l	#-1,d0
	CALLEXEC AllocSignal
	move.l	d0,d3
	bmi.s	amp_end

	moveq.l	#MP_Sizeof,d0
	move.l	#MEMF_PUBLIC+MEMF_CLEAR,d1
	CALLEXEC AllocMem
	move.l	d0,d2
	beq.s	amp_frees

	sub.l	a1,a1
	CALLEXEC FindTask
	move.l	d2,a0
	move.l	d0,MP_SigTask(a0)
	move.b	d3,MP_SigBit(a0)
	add.w	#MP_MsgList,a0
	bsr	InitList
amp_end:
	move.l	d2,d0
	movem.l	(sp)+,d2-d3/a6
	rts

amp_frees:
	move.l	d3,d0
	CALLEXEC FreeSignal
	bra.s	amp_end

;--- free MsgPort ------------------------------------------
; a1 <- struct MsgPort *mp;

FreeMsgPort:
	move.l	a2,-(sp)
	move.l	a1,d0
	beq.s	fmp_end

	move.l	a1,a2
	moveq.l	#0,d0
	move.b	MP_SigBit(a2),d0
	CALLEXEC FreeSignal
	moveq.l	#MP_Sizeof,d0
	move.l	a2,a1
	CALLEXEC FreeMem
fmp_end:
	move.l	(sp)+,a2
	rts

;--- new Message -------------------------------------------
; d0 <- ULONG size;
; a0 <- struct MsgPort *ReplyPort;
; -> struct Message *msg or 0

AllocMsg:
	movem.l	d2-d3,-(sp)
	move.l	d0,d2
	move.l	a0,d3
	beq.s	amsg_error

	move.l	#MEMF_PUBLIC+MEMF_CLEAR,d1
	CALLEXEC AllocMem
	tst.l	d0
	beq.s	amsg_end

	move.l	d0,a0
	move.l	d3,MN_ReplyPort(a0)
	move.w	d2,MN_Length(a0)
amsg_end:
	movem.l	(sp)+,d2-d3
	rts

amsg_error:
	moveq.l	#0,d0
	bra.s	amsg_end

;--- free Message ------------------------------------------
; a1 <- struct Message *msg;

FreeMsg:
	move.l	a1,d0
	beq.s	fmsg_end

	moveq.l	#0,d0
	move.w	MN_Length(a1),d0
	CALLEXEC FreeMem
fmsg_end:
	rts

;*** from exec.library *************************************

_Forbid:
	move.l	ExecBase(a4),a6
	jmp	-$084(a6)

_Permit:
	move.l	ExecBase(a4),a6
	jmp	-$08a(a6)

;*** from intuition.library ********************************

;--- interruptible system requester -------------------------
; Same stack args as _AutoRequest (window, body, pos, neg, pFlag,
; nFlag, width, height). Unlike AutoRequest it also waits on the
; handler's own packet port while the requester is up: a queued
; ACTION_DIE cancels the requester (-> 0 "abort"), unconditionally
; and independent of the "q" option - the unmount must never wait
; for a human. Anything else keeps the requester up; gadget clicks
; behave exactly like AutoRequest (1/0).
; Falls back to the blocking _AutoRequest on pre-V36 intuition.
_SysRequest:
	move.l	IntBase(a4),d0
	beq.w	_sreq_noui		;no intuition -> "abort"
	move.l	d0,a6
	cmp.w	#36,LIB_Version(a6)
	bcs.w	_AutoRequest		;tail call: same stack args
	movem.l	d2-d3/a2-a3,-(sp)
	movem.l	20(sp),a0-a3		;window/body/posText/negText
	moveq.l	#0,d0			;no extra IDCMP flags
	move.l	44(sp),d1		;width
	move.l	48(sp),d2		;height
	jsr	-360(a6)		;BuildSysRequest
	moveq.l	#1,d1
	cmp.l	d1,d0
	bls.s	_sreq_done		;0/1: intuition fallback = the answer
	move.l	d0,a2			;a2 = requester window
_sreq_wait:
;-- test for a queued ACTION_DIE BEFORE sleeping: its port signal may
;   already be consumed (by an earlier Wait), so testing only after
;   Wait would sleep forever on a packet that is already there
	bsr.s	_sreq_diepend
	tst.l	d0
	bne.s	_sreq_die
	move.l	86(a2),a0		;wd_UserPort
	moveq.l	#0,d0
	moveq.l	#0,d1
	move.b	MP_SigBit(a0),d1
	bset	d1,d0
	move.l	pr_MsgPort(a4),a0	;handler port: packets + change int
	move.b	MP_SigBit(a0),d1
	bset	d1,d0
	move.l	ExecBase(a4),a6
	jsr	Wait(a6)
	move.l	IntBase(a4),a6
	move.l	a2,a0
	sub.l	a1,a1			;no IDCMP result wanted
	moveq.l	#0,d0			;dont wait inside the handler call
	jsr	-600(a6)		;SysReqHandler
	tst.l	d0
	bmi.s	_sreq_wait		;no click yet: re-test DIE, re-wait
	bra.s	_sreq_answer		;0/1 = gadget clicked
_sreq_die:
	moveq.l	#0,d0			;dying -> "abort", no interaction
_sreq_answer:
	move.l	d0,d3			;answer survives FreeSysRequest
	move.l	IntBase(a4),a6
	move.l	a2,a0
	jsr	-372(a6)		;FreeSysRequest
	move.l	d3,d0
_sreq_done:
	movem.l	(sp)+,d2-d3/a2-a3
	rts
_sreq_noui:
	moveq.l	#0,d0
	rts

;-- is an ACTION_DIE packet waiting on the handler port?
; -> d0 = 1 yes / 0 no. Preserves a2/a6-relative state of the caller.
_sreq_diepend:
	movem.l	a0-a1/a6,-(sp)
	move.l	ExecBase(a4),a6
	jsr	Forbid(a6)
	move.l	pr_MsgPort(a4),a0
	move.l	MP_MsgList(a0),a0	;lh_Head
_srdp_walk:
	move.l	(a0),d0			;ln_Succ (0 = tail sentinel)
	beq.s	_srdp_no
	move.l	LN_Name(a0),d1		;&DosPacket
	beq.s	_srdp_next
	move.l	d1,a1
	moveq.l	#5,d1			;ACTION_DIE
	cmp.l	DP_Type(a1),d1
	beq.s	_srdp_yes
_srdp_next:
	move.l	d0,a0
	bra.s	_srdp_walk
_srdp_yes:
	jsr	Permit(a6)
	moveq.l	#1,d0
	movem.l	(sp)+,a0-a1/a6
	rts
_srdp_no:
	jsr	Permit(a6)
	moveq.l	#0,d0
	movem.l	(sp)+,a0-a1/a6
	rts

_AutoRequest:
	movem.l	d2-d3/a2-a3,-(sp)
	movem.l	20(sp),a0-a3
	movem.l	36(sp),d0-d3
	move.l	IntBase(a4),a6
	jsr	-$15c(a6)
	movem.l	(sp)+,d2-d3/a2-a3
	rts

;*** exFAT mount: up-case table and volume setup **********

ExFreeUpper:
	movem.l	d0-d1/a0-a1/a6,-(sp)
	move.l	ExUpper(a4),d0
	beq	efu_end
	move.l	d0,a1
	move.l	ExUpperSize(a4),d0
	CALLEXEC FreeMem
	clr.l	ExUpper(a4)
efu_end:
	movem.l	(sp)+,d0-d1/a0-a1/a6
	rts

ExLoadUpper:
	movem.l	d2-d3/a3,-(sp)
	bsr	ExFreeUpper
	tst.l	ExUpcaseClu(a4)
	beq	elu_end			;no table
	sub.l	a1,a1
	bsr	ExScanUpper		;check, count the ranges
	tst.l	d0
	beq	elu_end
	move.w	d1,ExRanges(a4)
	moveq.l	#0,d0
	move.w	d1,d0
	lsl.l	#3,d0
	add.l	#EXUP_RANGES,d0
	move.l	d0,ExUpperSize(a4)
	moveq.l	#MEMF_PUBLIC,d1
	CALLEXEC AllocMem
	tst.l	d0
	beq	elu_end
	move.l	d0,a3
	move.l	d0,a1
	moveq.l	#1,d0			;units 0 and 1
	move.l	#$00020002,d2
	move.w	#512/2-1,d1
elu_ident:
	move.l	d0,(a1)+		;identity map first, two units at a time
	add.l	d2,d0
	dbf	d1,elu_ident
	move.l	a3,a1
	bsr	ExScanUpper		;fill in
	tst.l	d0
	beq	elu_drop
	move.w	d1,ExRanges(a4)
	move.l	a3,a1
	moveq.l	#0,d0
elu_ascii:
	move.w	d0,d1
	cmp.w	#'a',d0
	bcs	elu_acmp
	cmp.w	#'z',d0
	bhi	elu_acmp
	sub.w	#32,d1
elu_acmp:
	cmp.w	(a1)+,d1
	bne	elu_drop		;not the mandatory ASCII mapping
	addq.w	#1,d0
	cmp.w	#128,d0
	bcs	elu_ascii
	moveq.l	#0,d2
	move.w	ExRanges(a4),d2
	lea	EXUP_PAGES(a3),a0
	lea	EXUP_RANGES(a3),a1
	moveq.l	#0,d0			;page start
	moveq.l	#0,d1			;ranges below it
elu_page:
	cmp.l	d2,d1
	bcc	elu_pset
	moveq.l	#0,d3
	move.w	(a1),d3
	cmp.l	d0,d3
	bcc	elu_pset		;starts in this page or later
	addq.l	#1,d1
	addq.l	#8,a1
	bra	elu_page
elu_pset:
	move.w	d1,(a0)+
	add.l	#$100,d0
	cmp.l	#$10100,d0
	bcs	elu_page
	move.l	a3,ExUpper(a4)
	bra	elu_end
elu_drop:
	move.l	a3,a1
	move.l	ExUpperSize(a4),d0
	CALLEXEC FreeMem
elu_end:
	movem.l	(sp)+,d2-d3/a3
	rts

; a1 <- 512 words to fill, then the ranges, or 0 to check and count;
; d0 -> BOOL (table valid), d1 -> ranges

ExScanUpper:
	movem.l	d2-d7/a2-a3,-(sp)
	lea	-12(sp),sp
	clr.l	8(sp)			;checksum
	move.l	sp,a3			;scratch range for counting
	move.l	a1,d0
	beq	esc_start
	lea	EXUP_RANGES-8(a1),a3	;before the first range
esc_start:
	moveq.l	#0,d2			;ranges
	move.l	ExUpcaseLen(a4),d4	;bytes to go
	beq	esc_fail		;empty
	btst	#0,d4
	bne	esc_fail		;odd
	cmp.l	#$40000,d4
	bhi	esc_fail		;longer than 2 words per unit
	move.l	ExUpcaseClu(a4),d0
	bsr	Cluster2Block
	move.l	d0,d5			;block
	moveq.l	#0,d6			;unit index
	moveq.l	#0,d7			;1 = next word is a skip count
esc_block:
	tst.l	d4
	beq	esc_done
	move.l	a1,-(sp)
	move.l	d5,d0
	bsr	ReadSingle
	move.l	(sp)+,a1
	tst.l	d0
	beq	esc_fail		;unreadable
	move.l	d0,a2
	moveq.l	#0,d3
	move.w	BlockSize(a4),d3
	cmp.l	d4,d3
	bls	esc_len
	move.l	d4,d3
esc_len:
	sub.l	d3,d4
	addq.l	#1,d5
	move.l	a1,d0
	bne	esc_words		;checksum done in the first pass
	move.l	d7,-(sp)
	move.l	a2,a0
	move.w	d3,d0
	subq.w	#1,d0
	move.l	12(sp),d1
esc_sum:
	ror.l	#1,d1
	moveq.l	#0,d7
	move.b	(a0)+,d7
	add.l	d7,d1
	dbf	d0,esc_sum
	move.l	d1,12(sp)
	move.l	(sp)+,d7
esc_words:
	lsr.l	#1,d3			;words in this block
	subq.l	#1,d3
	bmi	esc_block
esc_word:
	moveq.l	#0,d0
	move.w	(a2)+,d0
	ReverseW d0			;little endian
	tst.w	d7
	beq	esc_plain
	moveq.l	#0,d7
	add.l	d0,d6			;skip: identity
	cmp.l	#$10000,d6
	bhi	esc_fail		;run past the last unit
	bra	esc_next
esc_plain:
	cmp.l	#$10000,d6
	bcc	esc_fail		;entry past the last unit
	cmp.w	#$ffff,d0
	bne	esc_unit
	cmp.l	d0,d6
	bne	esc_mark
	tst.w	d3
	bne	esc_mark
	tst.l	d4
	beq	esc_inc			;last word: FFFF maps itself
esc_mark:
	moveq.l	#1,d7
	bra	esc_next
esc_unit:
	cmp.l	#512,d6
	bcc	esc_high
	move.l	a1,d1
	beq	esc_inc
	move.l	d6,d1
	add.l	d1,d1
	move.w	d0,(a1,d1.l)
	bra	esc_inc
esc_high:
	sub.w	d6,d0			;delta
	beq	esc_inc			;unchanged
	tst.l	d2
	beq	esc_new
	cmp.w	4(a3),d0
	bne	esc_new
	move.w	d6,d1
	sub.w	2(a3),d1		;distance to the last unit
	subq.w	#1,d1
	bne	esc_two
	tst.w	6(a3)
	beq	esc_grow		;every unit
	bra	esc_new
esc_two:
	subq.w	#1,d1
	bne	esc_new
	tst.w	6(a3)
	bne	esc_grow		;every second unit
	move.w	(a3),d1
	cmp.w	2(a3),d1
	bne	esc_new
	move.w	#1,6(a3)		;a single unit becomes every second
esc_grow:
	move.w	d6,2(a3)
	bra	esc_inc
esc_new:
	addq.l	#1,d2
	move.l	a1,d1
	beq	esc_put
	cmp.w	ExRanges(a4),d2
	bhi	esc_fail		;more than counted
	addq.l	#8,a3
esc_put:
	move.w	d6,(a3)
	move.w	d6,2(a3)
	move.w	d0,4(a3)
	clr.w	6(a3)
esc_inc:
	addq.l	#1,d6
esc_next:
	dbf	d3,esc_word
	bra	esc_block
esc_done:
	tst.w	d7
	bne	esc_fail		;ends in a run marker
	cmp.l	#$10000,d6
	bne	esc_fail		;not every unit
	move.l	a1,d0
	bne	esc_ok
	move.l	8(sp),d0
	cmp.l	ExUpcaseSum(a4),d0
	bne	esc_fail		;TableChecksum differs
esc_ok:
	move.l	d2,d1
	moveq.l	#1,d0
	bra	esc_end
esc_fail:
	moveq.l	#0,d0
esc_end:
	lea	12(sp),sp
	movem.l	(sp)+,d2-d7/a2-a3
	rts

;--- exFAT volume setup ------------------------------------
; Finds the allocation bitmap and the up-case table in the root dir
; and schedules the free cluster count.

ExFatMount:
	movem.l	d2-d4/a2,-(sp)
	moveq.l	#0,d4			;no unknown entries
	moveq.l	#0,d0
	move.l	d0,ExBitmapClu(a4)
	move.l	d0,ExBitmapLen(a4)
	move.l	d0,ExUpcaseClu(a4)
	move.l	d0,ExUpcaseLen(a4)
	move.l	RootCluster(a4),d0
	bsr	Cluster2Block
	move.l	d0,d2
	moveq.l	#0,d3
exm_loop:
	move.l	d2,d0
	beq	exm_done		;end of root dir
	bsr	ReadDirBlock
	tst.l	d0
	beq	exm_done
	move.l	d0,a2
	add.w	d3,a2
	move.b	(a2),d0
	beq	exm_done		;unused: end of dir
	cmp.b	#$81,d0
	beq	exm_bitmap
	cmp.b	#$82,d0
	beq	exm_upcase
	cmp.b	#$83,d0
	beq	exm_next
	cmp.b	#$85,d0
	beq	exm_next
	and.b	#$e0,d0
	cmp.b	#$80,d0
	bne	exm_next
	moveq.l	#1,d4			;an unknown critical entry
exm_next:
	bsr	NextMSDE
	bra	exm_loop
exm_bitmap:
	move.b	1(a2),d0
	move.b	ExActiveFat+1(a4),d1
	eor.b	d1,d0
	btst	#0,d0
	bne	exm_next		;belongs to the other FAT
	ReadLE_L 20,a2,d0,d1
	move.l	d0,ExBitmapClu(a4)
	ReadLE_L 24,a2,d0,d1
	move.l	d0,ExBitmapLen(a4)
	bra	exm_next
exm_upcase:
	ReadLE_L 4,a2,d0,d1
	move.l	d0,ExUpcaseSum(a4)
	ReadLE_L 20,a2,d0,d1
	move.l	d0,ExUpcaseClu(a4)
	ReadLE_L 24,a2,d0,d1
	move.l	d0,ExUpcaseLen(a4)
	ReadLE_L 28,a2,d0,d1
	tst.l	d0
	beq	exm_next
	clr.l	ExUpcaseLen(a4)		;4 GBytes and more: no valid table
	bra	exm_next
exm_done:
	bsr	ExLoadUpper
	moveq.l	#0,d0
	move.l	d0,BackgroundData(a4)
	move.l	d0,FreeClusters(a4)
	move.l	d0,NextFreeCluster(a4)
	tst.w	d4
	bne	exm_nobitmap		;what it stands for could break
	move.l	ExBitmapClu(a4),d2
	beq	exm_nobitmap
	move.l	ExBitmapLen(a4),d3
	bsr	ExFragmented
	tst.l	d0
	bne	exm_nobitmap		;it is used as one piece
	lea	ScanExBitmap(pc),a0
	move.l	a0,BackgroundJob(a4)	;count free clusters when idle
	bra	exm_end
exm_nobitmap:
	clr.l	BackgroundJob(a4)
	move.l	#ID_WRITE_PROT,DiskState(a4)
exm_end:
	movem.l	(sp)+,d2-d4/a2
	rts

; d2 <- first cluster, d3 <- length in bytes (both trashed);
; d0 -> BOOL (a FAT entry points elsewhere than to the next cluster)

ExFragmented:
	subq.l	#1,d3
	move.w	BlockShift(a4),d0
	add.w	ClusterShift(a4),d0
	lsr.l	d0,d3			;# links
	bra	xfr_next
xfr_loop:
	move.l	d2,d0
	bsr	GetFATEntry
	addq.l	#1,d2
	moveq.l	#2,d1
	cmp.l	d1,d0
	blt	xfr_step		;no link written: one piece
	cmp.l	d2,d0
	bne	xfr_yes
xfr_step:
	subq.l	#1,d3
xfr_next:
	tst.l	d3
	bgt	xfr_loop
	moveq.l	#0,d0
	rts
xfr_yes:
	moveq.l	#1,d0
	rts

;*** fat95's own exFAT entries ****************************

ExGuid:					;c4fc05ee-196d-4d94-a76e-eb80c43987df
	dc.b	$ee,$05,$fc,$c4,$6d,$19,$94,$4d
	dc.b	$a7,$6e,$eb,$80,$c4,$39,$87,$df

; a0 <- &entry; Z -> one of fat95's own entries; d0/a1 trashed

ExIsOwn:
	cmp.b	#$e0,(a0)
	bne	eio_end
	tst.b	1(a0)			;no allocation
	bne	eio_end
	lea	ExGuid(pc),a1
	move.l	2(a0),d0
	cmp.l	(a1)+,d0
	bne	eio_end
	move.l	6(a0),d0
	cmp.l	(a1)+,d0
	bne	eio_end
	move.l	10(a0),d0
	cmp.l	(a1)+,d0
	bne	eio_end
	move.l	14(a0),d0
	cmp.l	(a1),d0
eio_end:
	rts

; a0 <- &ExtMSDirEntry; d1 -> protection bits; d0 trashed. Hidden,
; system, archive and read only come from the attributes, which other
; systems change, the rest from the own entry.

ExCurProt:
	move.l	d2,-(sp)
	move.b	MSDE_Flags(a0),d0
	FAT_TO_DOS_PROTECTION
	tst.b	XMSDE_Meta(a0)
	bpl	ecp_end			;no own entry
	move.l	XMSDE_Prot(a0),d0
	and.l	#$ffffff4a,d0		;all but h, p, a, w and d
	moveq.l	#5,d2
	and.b	XMSDE_Prot+3(a0),d2
	beq	ecp_or			;w and d as read only says
	btst	#0,MSDE_Flags(a0)
	beq	ecp_or			;read only cleared since
	and.b	#$fa,d1
	or.b	d2,d1			;only one of w and d
ecp_or:
	or.l	d0,d1
ecp_end:
	move.l	(sp)+,d2
	rts

; a0 <- struct XLock * with the read-only attribute set, d0 <- protection
; bit, 0 = delete, 2 = write; Z -> the own entry allows it after all

ExMayDo:
	movem.l	d0-d2/a0-a1,-(sp)
	move.l	d0,d2
	cmp.w	#-2,FATType(a4)
	bne	emd_no
	lea	XL_MSDE(a0),a0
	tst.b	XMSDE_Meta(a0)
	bpl	emd_no			;read only as the attribute says
	bsr	ExCurProt
	btst	d2,d1
	bra	emd_end
emd_no:
	moveq.l	#-1,d0			;Z clear: refused
emd_end:
	movem.l	(sp)+,d0-d2/a0-a1
	rts

; a0 <- &ExtMSDirEntry with XMSDE_Prot, XMSDE_Owner and the comment
; length in XMSDE_Meta; d0 -> 0 when the attributes hold all of it

ExNeedMeta:
	moveq.l	#1,d0
	tst.l	XMSDE_Owner(a0)
	bne	enm_end
	moveq.l	#$7f,d0
	and.b	XMSDE_Meta(a0),d0
	bne	enm_end
	move.l	XMSDE_Prot(a0),d0
	and.l	#$ffffff4a,d0		;r, e, s, group or other bits
	bne	enm_end
	moveq.l	#5,d0
	and.b	XMSDE_Prot+3(a0),d0
	beq	enm_end			;w and d both allowed..
	subq.b	#5,d0			;..or both not
enm_end:
	rts

; a0 <- &ExtMSDirEntry, a1 <- &buffer, d0 <- comment length;
; copies the comment from the own entries of the set on the volume

ExReadComment:
	movem.l	d2-d6/a2-a3,-(sp)
	move.l	a1,a3
	move.l	d0,d5
	move.l	XMSDE_Key(a0),d2
	beq	erc_end
	moveq.l	#0,d3
	move.w	XMSDE_Offset(a0),d3
	move.l	d2,d0
	bsr	ReadDirBlock
	tst.l	d0
	beq	erc_end
	move.l	d0,a2
	moveq.l	#0,d4
	move.b	1(a2,d3.l),d4		;secondary count
erc_loop:
	subq.w	#1,d4
	bmi	erc_end
	bsr	NextMSDE
	move.l	d2,d0
	beq	erc_end
	bsr	ReadDirBlock
	tst.l	d0
	beq	erc_end
	move.l	d0,a0
	add.w	d3,a0
	bsr	ExIsOwn
	bne	erc_loop
	moveq.l	#0,d0
	move.b	EXO_KIND(a0),d0
	subq.w	#1,d0
	bmi	erc_loop		;not a comment part
	mulu.w	#EXO_PART,d0		;its offset in the comment
	move.w	d5,d6
	sub.w	d0,d6
	ble	erc_loop		;beyond the comment
	moveq.l	#EXO_PART,d1
	cmp.w	d1,d6
	bls	erc_n
	move.w	d1,d6
erc_n:
	lea	(a3,d0.w),a1
	lea	EXO_TEXT(a0),a0
	subq.w	#1,d6
erc_copy:
	move.b	(a0)+,(a1)+
	dbf	d6,erc_copy
	bra	erc_loop
erc_end:
	movem.l	(sp)+,d2-d6/a2-a3
	rts

;--- rewrite the own entries of an exFAT set ---------------
; Primary, stream and name entries stay byte for byte, so do entries of
; others. Own entries follow them when XMSDE_Prot, XMSDE_Owner or the
; comment need them; a set that grows moves to free entries. The primary
; and stream entries are written from the XLock last.
; a0 <- struct XLock *object, a1 <- &new comment of the length in
; XMSDE_Meta, or 0 to keep the comment; d0 -> BOOL ok

ESM_SET		= -19*32
ESM_TEXT	= ESM_SET-7*EXO_PART-1	;room for 7 parts
ESM_NEED	= ESM_TEXT-1
ESM_META	= ESM_TEXT-2

ExSetMeta:
	link.w	a5,#ESM_META
	movem.l	d2-d7/a2-a3,-(sp)
	move.l	a0,a3
	move.l	a1,a2			;new comment
	tst.l	XL_Parent(a3)
	beq	esm_ok			;the root has no set
	lea	XL_MSDE(a3),a0
	bsr	ExNeedMeta
	tst.l	d0
	sne	ESM_NEED(a5)
	bne	esm_set
	tst.b	XL_MSDE+XMSDE_Meta(a3)
	bmi	esm_set			;own entries to remove
	lea	XL_MSDE(a3),a0
	bsr	ExWriteStd		;a standard set stays one
	bra	esm_end

;- - read the set - - - - - - - - - - - - - - - - - - - - -

esm_set:
	bsr	esm_clrtext
	move.l	XL_Key(a3),d2
	moveq.l	#0,d3
	move.w	XL_Offset(a3),d3
	move.l	d2,d0
	beq	esm_fail
	bsr	ReadDirBlock
	tst.l	d0
	beq	esm_fail
	move.l	d0,a0
	moveq.l	#0,d7
	move.b	1(a0,d3.l),d7
	addq.w	#1,d7			;entries in the set
	moveq.l	#19,d0
	cmp.w	d0,d7
	bhi	esm_fail
	moveq.l	#0,d5			;offset in ESM_SET
	move.w	d7,d4
	subq.w	#1,d4
esm_read:
	move.l	d2,d0
	beq	esm_fail
	bsr	ReadDirBlock
	tst.l	d0
	beq	esm_fail
	move.l	d0,a0
	add.w	d3,a0
	lea	ESM_SET(a5),a1
	add.w	d5,a1
	moveq.l	#8-1,d0
esm_rcopy:
	move.l	(a0)+,(a1)+
	dbf	d0,esm_rcopy
	add.w	#32,d5
	bsr	NextMSDE
	dbf	d4,esm_read

;- - keep the entries of others, take the comment out - - -

	moveq.l	#0,d0
	move.b	ESM_SET+32+3(a5),d0	;name length
	add.w	#14,d0
	divu.w	#15,d0
	addq.w	#2,d0
	move.w	d0,d4			;where the kept entries go
	move.w	d0,d5			;entry looked at
esm_scan:
	cmp.w	d7,d5
	bcc	esm_scanned
	lea	ESM_SET(a5),a0
	move.w	d5,d0
	lsl.w	#5,d0
	add.w	d0,a0
	bsr	ExIsOwn
	beq	esm_own
	lea	ESM_SET(a5),a1
	move.w	d4,d0
	lsl.w	#5,d0
	add.w	d0,a1
	moveq.l	#8-1,d0
esm_kcopy:
	move.l	(a0)+,(a1)+
	dbf	d0,esm_kcopy
	addq.w	#1,d4
	bra	esm_snext
esm_own:
	moveq.l	#0,d0
	move.b	EXO_KIND(a0),d0
	subq.w	#1,d0
	bmi	esm_snext		;the protection entry is made anew
	cmp.w	#7,d0
	bcc	esm_snext
	mulu.w	#EXO_PART,d0
	lea	ESM_TEXT(a5),a1
	add.w	d0,a1
	lea	EXO_TEXT(a0),a0
	moveq.l	#EXO_PART-1,d0
esm_tcopy:
	move.b	(a0)+,(a1)+
	dbf	d0,esm_tcopy
esm_snext:
	addq.w	#1,d5
	bra	esm_scan
esm_scanned:
	move.l	a2,d0
	beq	esm_keep
	bsr	esm_clrtext
	moveq.l	#$7f,d1
	and.b	XL_MSDE+XMSDE_Meta(a3),d1
	lea	ESM_TEXT(a5),a1
	bra	esm_cnext
esm_ccopy:
	move.b	(a2)+,(a1)+
esm_cnext:
	dbf	d1,esm_ccopy
esm_keep:

;- - own entries - - - - - - - - - - - - - - - - - - - - -

	moveq.l	#0,d5			;# own entries
	tst.b	ESM_NEED(a5)
	beq	esm_count
	moveq.l	#$7f,d5
	and.b	XL_MSDE+XMSDE_Meta(a3),d5
	add.w	#EXO_PART-1,d5
	divu.w	#EXO_PART,d5
	and.l	#$ffff,d5
	addq.w	#1,d5			;protection entry and comment parts
	move.w	d4,d0
	add.w	d5,d0
	cmp.w	#19,d0
	bls	esm_count
	moveq.l	#$7f,d0
	and.b	XL_MSDE+XMSDE_Meta(a3),d0
	bne	esm_toobig		;no room for the comment
	moveq.l	#0,d5			;protection and owner: attributes only
esm_count:
	clr.b	ESM_META(a5)
	tst.w	d5
	beq	esm_built
	moveq.l	#$7f,d0
	and.b	XL_MSDE+XMSDE_Meta(a3),d0
	bset	#7,d0
	move.b	d0,ESM_META(a5)
	lea	ESM_SET(a5),a0
	move.w	d4,d0
	lsl.w	#5,d0
	add.w	d0,a0
	lea	ESM_TEXT(a5),a2
	moveq.l	#0,d6			;kind
	move.w	d5,d1
	subq.w	#1,d1
esm_build:
	clr.l	16(a0)
	clr.l	20(a0)
	clr.l	24(a0)
	clr.l	28(a0)
	move.w	#$e000,(a0)		;vendor extension, no allocation
	lea	ExGuid(pc),a1
	move.l	(a1)+,2(a0)
	move.l	(a1)+,6(a0)
	move.l	(a1)+,10(a0)
	move.l	(a1),14(a0)
	move.b	d6,EXO_KIND(a0)
	bne	esm_part
	move.l	XL_MSDE+XMSDE_Prot(a3),d0
	WriteLE_L EXO_PROT,a0,d0
	move.l	XL_MSDE+XMSDE_Owner(a3),d0
	WriteLE_W EXO_GID,a0,d0
	move.w	XL_MSDE+XMSDE_Owner(a3),d0
	WriteLE_W EXO_UID,a0,d0
	moveq.l	#$7f,d0
	and.b	XL_MSDE+XMSDE_Meta(a3),d0
	move.b	d0,EXO_CLEN(a0)
	bra	esm_bnext
esm_part:
	lea	EXO_TEXT(a0),a1
	moveq.l	#EXO_PART-1,d0
esm_pcopy:
	move.b	(a2)+,(a1)+
	dbf	d0,esm_pcopy
esm_bnext:
	add.w	#32,a0
	addq.w	#1,d6
	dbf	d1,esm_build
esm_built:
	add.w	d5,d4			;entries in the new set
	move.b	d4,ESM_SET+1(a5)
	subq.b	#1,ESM_SET+1(a5)	;secondary count

;- - write it - - - - - - - - - - - - - - - - - - - - - - -

	cmp.w	d7,d4
	bhi	esm_move
	move.l	XL_Key(a3),d2		;same place
	moveq.l	#0,d3
	move.w	XL_Offset(a3),d3
	lea	ESM_SET(a5),a2
	bsr	ExWriteSet
	tst.l	d0
	beq	esm_fail
	sub.w	d4,d7			;entries left over behind it
	bsr	esm_free
	bra	esm_std
esm_move:
	moveq.l	#0,d0
	move.w	d4,d0
	move.l	d0,-(sp)
	move.l	XL_Parent(a3),-(sp)
	bsr	ExFindSlots
	addq.l	#8,sp
	tst.l	d0
	beq	esm_fail
	move.l	d0,d2
	move.l	d1,d3
	movem.l	d2-d3,-(sp)		;the new place
	lea	ESM_SET(a5),a2
	bsr	ExWriteSet
	movem.l	(sp)+,d2-d3
	tst.l	d0
	beq	esm_undo		;the old set stays
	move.l	XL_Key(a3),d0
	moveq.l	#0,d1
	move.w	XL_Offset(a3),d1
	move.l	d2,XL_Key(a3)
	move.w	d3,XL_Offset(a3)
	move.l	d2,XL_MSDE+XMSDE_ExtKey(a3)
	move.w	d3,XL_MSDE+XMSDE_ExtOffset(a3)
	move.l	d0,d2
	move.l	d1,d3
	bsr	esm_free		;the old set
esm_std:
	move.b	ESM_META(a5),XL_MSDE+XMSDE_Meta(a3)
	bmi	esm_wstd
	clr.l	XL_MSDE+XMSDE_Owner(a3)	;the attributes hold all
esm_wstd:
	lea	XL_MSDE(a3),a0
	bsr	ExWriteStd
	bra	esm_end
esm_ok:
	moveq.l	#TRUE,d0
esm_end:
	movem.l	(sp)+,d2-d7/a2-a3
	unlk	a5
	rts
esm_toobig:
	move.w	#220,ErrorNum(a4)	;comment too big
	bra	esm_fail
esm_undo:
	move.w	d4,d7
	bsr	esm_free		;what was written of the new set
esm_fail:
	moveq.l	#FALSE,d0
	bra	esm_end

; d2/d3 <- first entry, d7 <- # entries to free, may be 0

esm_free:
	subq.w	#1,d7
	bmi	esm_fend
	move.l	d2,d0
	beq	esm_fend
	bsr	ReadDirBlock
	tst.l	d0
	beq	esm_fend
	bsr	BlockChanged
	move.l	d0,a0
	bclr	#7,(a0,d3.l)		;no longer in use
	bsr	NextMSDE
	bra	esm_free
esm_fend:
	rts

esm_clrtext:
	lea	ESM_TEXT(a5),a0
	moveq.l	#7*EXO_PART-1,d0
esm_clr:
	clr.b	(a0)+
	dbf	d0,esm_clr
	rts

; a2 <- &entries, d4 <- # entries, d2/d3 <- where they go;
; d2/d3 -> behind them, d0 -> BOOL ok

ExWriteSet:
	movem.l	d4/a2,-(sp)
	subq.w	#1,d4
ewt_next:
	move.l	d2,d0
	beq	ewt_done
	bsr	ReadDirBlock
	tst.l	d0
	beq	ewt_done
	bsr	BlockChanged
	move.l	d0,a0
	add.w	d3,a0
	moveq.l	#8-1,d0
ewt_copy:
	move.l	(a2)+,(a0)+
	dbf	d0,ewt_copy
	bsr	NextMSDE
	dbf	d4,ewt_next
	moveq.l	#TRUE,d0
ewt_done:
	movem.l	(sp)+,d4/a2
	rts


	cnop	0,4

;*** constants and initialzed vars *************************


;--- Text for den Nutzer -----------------------------------

UIModule:
	dc.b	"loca"
	dc.l	uit_e1-uit_s1
uit_s1:
	dc.b	 1,"Abort",0
	dc.b	 2,"Skip",0
	dc.b	 3,"Retry",0
	dc.b	 4,"Please reinsert the disk \n",$22,"%s",$22,"!",0
	dc.b	 5,"%s:\nRead error %ld at block %lu.",0
	dc.b	 6,"%s:\nWrite error %ld at block %lu.",0
	dc.b	 7,"%s:\nUpdate error %ld.",0
	dc.b	 8,"created",0
	dc.b	 9,"last accessed",0
	dc.b	10,"Checking directories...",0
	dc.b	11,"Checking file allocation table...",0
	dc.b	12,"Searching for lost files...",0
	dc.b	13,"%lu error(s) fixed!",0
	dc.b	14,"Everything is fine :)",0
	dc.b	15,"Erasing free disk space...",0
	dc.b	16,"Press <ESC> to abort.",0
	dc.b	 0
	even
NUMUITEXTS	= 16

uit_e1:
	dc.b	"oem "
	dc.l	uit_e2-uit_s2
uit_s2:
	dc.l	$5fad9b9c, $5f9d7c15, $5f5fa6ae, $aac45f7e
	dc.l	$f8f1fd33, $60e6e3f9, $5f31a7af, $acab5fa8
	dc.l	$41414141, $8e8f9280, $45904545, $49494949
	dc.l	$44a54f4f, $4f4f99fe, $ed555555, $9a595fe1
uit_e2:
	dc.l	0
	cnop	0,4
CodeEnd:

;*** That's all folks!! ************************************
		end
