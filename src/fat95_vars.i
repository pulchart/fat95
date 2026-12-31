; fat95 handler globals, offsets from the base in a4. debug95 dumps them,
; tools/parse_debug95.py reads them and make runs its --check first.
; rs sets the field size; .w or .l at the start of a comment allows that
; wider access in fat95.s too.

;Debug Info
	rsreset
DebugSize		rs.l	1
DebugVersion		rs.w	1		;version << 8 + revision
			rs.w	1		;unused

;system linkage
DosBase			rs.l	1
DeviceNode		rs.l	1
VolumeNode		rs.l	1
StartupMsg		rs.l	1

DosPacket		rs.l	1
pr_MsgPort		rs.l	1
ReplyPort		rs.l	1
SignalSet		rs.l	1

ExecBase		rs.l	1
IntBase			rs.l	1
TimeRequest		rs.l	1

;mfm.device
DevName			rs.l	1
UnitNumber		rs.l	1
DeviceFlags		rs.l	1
DiskRequest		rs.l	1
DiskReq2		rs.l	1
ReadCmd			rs.w	1		;.l, also longword with WriteCmd
WriteCmd		rs.w	1
UpdateCmd		rs.w	1
CmdFlags		rs.w	1
QueryResult		rs.b	16		;embedded struct NSDeviceQueryResult

;CmdFlags
;$0001	ETD_ commands available
;$0002  TD64 commands available
;$0004	SCSI mode active
;$0008	use CMD_UPDATE
;$0010	TJ commands available
;$0100  show extra date stamps as file comments
;$0200  store last read date
;$0400	convert short names to lowercase
;$0800	lowercase short names, first letter too
;$1000	quiet: suppress error requesters ("q" option)
;$2000	mount used: claim a partition another handler already serves
;	("m" option; the user's own risk, writes corrupt the volume)
;$4000	exFAT volumes on ("e" option, on by default)

;logical partition layout
BlockSize		rs.w	1
BlockShift		rs.w	1		;log2(Bytes/Block)
BlockMask		rs.l	1		;Byte mask
FirstBlock		rs.l	1		;partition offset from media start
TotalBlocks		rs.l	1		;Partition size
HiddenBlocks		rs.l	1		;offset from partition table instance or 0
PartitionNum		rs.w	1		;0 = no partition table
BlocksPerTrack		rs.w	1
Surfaces		rs.w	1
NumFATCopies		rs.b	1
BlocksPerCluster	rs.b	1
RootDirEntries		rs.w	1
FATStartBlock		rs.w	1
BlocksPerFAT		rs.l	1
RootStartBlock		rs.l	1
RootDirEnd		rs.l	1
LastCluster		rs.l	1
ClusterShift		rs.w	1		;log2(Blocks/Cluster)
ClusterSniff		rs.w	1		;# blocks in last cluster if smaller
DirtyShift		rs.w	1		;log2(Bytes/dirty flag), see BB_DirtyFlags
ExActiveFat		rs.w	1		;exFAT, 1: the 2. FAT and bitmap are active
ClusterSize		rs.l	1
ClusterMask		rs.l	1		;Byte mask
ClusterBlockMask	rs.l	1		;block number mask
RootCluster		rs.l	1
FSInfoBlock		rs.l	1
BootSignature		rs.l	1

;partition search
LastReadBlock		rs.l	1		;last block read, for debugging
LastReadError		rs.b	1
SearchCount		rs.b	1
SearchMode		rs.b	1
PartitionSelector	rs.b	1		;resolved partition selector (0..255)

;physikal media layout
PhysSize		rs.l	1		;device sector size in bytes, 512 at least
PhysShift		rs.w	1		;log2(Blocks/Sector)
PhysFlags		rs.w	1
TotalSectors		rs.l	1
Cylinders		rs.l	1
CylSectors		rs.l	1

;File Allocation Table
FATBuffer		rs.l	1
FATBufSize		rs.l	1		;in bytes and in..
FATBNum			rs.l	1		;..blocks (per segment for FAT32)
FATFlags		rs.l	1
FATType			rs.w	1		;0 = FAT12, 1 = FAT16, -1 = FAT32, -2 = exFAT, 2 = auto
PartClaimed		rs.w	1		;1 = our partition is mounted by another
						;handler (access errors map to 202 "in use")
FAT32List		rs.b	12		;embedded struct List

;Block buffer
BufList			rs.b	12		;embedded struct List
NormBufsUsed		rs.w	1		;dont reorder these 4!!!
NormBufsNum		rs.w	1
DirBufsUsed		rs.w	1
DirBufsMin		rs.w	1
SingleBuf		rs.l	1
SingleSize		rs.l	1

;XLock`s
RootXLock		rs.l	1
NewObject		rs.l	1

;FileHandleExtensions
FileList		rs.b	12		;embedded struct List
RecordList		rs.l	1		;first struct RecordLock or 0

;volume properties
SerialNum		rs.l	1
DiskType		rs.l	1		;ID_ value, -1 = no disk
DiskState		rs.l	1		;80 = write protected, 81 = validating,
						;82 = validated
FreeClusters		rs.l	1
NextFreeCluster		rs.l	1		;scan for free clusters starting here
LastVolName		rs.b	14		;14 chars

;status flags
ErrorNum		rs.w	1		;0 (OK) or DOS error #
InhibitNest		rs.w	1		;INHIBITED
DiskChanged		rs.w	1
NewFlags		rs.w	1
NoRequest		rs.w	1		;suppress requester
PleaseUnmount		rs.w	1
SoftLocked		rs.w	1		;write protection..
PassKey			rs.l	1		;..with key
NumLocks		rs.l	1

;background activity
BackgroundJob		rs.l	1
BackgroundData		rs.l	1

;private DosEnvec duplicate
EnvecBuf		rs.b	80
NumBuffers	= EnvecBuf+DE_NumBuffers+2 ;.w
BufMemType	= EnvecBuf+DE_BufMemType
DosType		= EnvecBuf+DE_DosType

;Interrupt-Server
ChangeInt		rs.b	24		;embedded struct Interrupt

;report disk change
InputRequest		rs.l	1
InputEvent		rs.b	24		;embedded struct InputEvent

;direct SCSI
SCSIStruct		rs.b	32
SCSICmdLine		rs.b	16
SCSIBuffer		rs.l	1

;progress display
GrafBase		rs.l	1

;user interface texts
UIText			rs.b	64

;unicode maps
CodePage		rs.l	1
InvCodeLen		rs.l	1
InvCodePage		rs.l	1

;OEM charset maps: one block, the inverse map then the forward one
OemPage			rs.l	1		;Amiga $a0..$ff -> upper case OEM
InvOemPage		rs.l	1		;OEM $80..$ff -> Amiga

;SCSI Sense data
SenseBuffer		rs.b	258

;FSInfo publication and per-insertion I/O state
FSInfoUnknown		rs.w	1		;trusted marker or recursion guard
FSInfoDirty		rs.w	1
MediaGeneration		rs.l	1
MountGeneration		rs.l	1
WriteFault		rs.w	1
DiscardBuffers		rs.w	1
ReadFailures		rs.l	1
CheckComplete		rs.w	1
ScanActive		rs.w	1

DirtyReady		rs.w	1		;the dirty flag is in use on this mount
DirtyEligible		rs.w	1		;every copy of the dirty flag was clean at mount
DirtyCycle		rs.w	1
DirtyIO			rs.w	1
ExBitmapClu		rs.l	1		;first cluster of the allocation bitmap
ExBitmapLen		rs.l	1		;bitmap size in bytes
ExUpcaseClu		rs.l	1		;first cluster of the up-case table
ExUpcaseLen		rs.l	1		;up-case table size in bytes
ClusterBlocks		rs.l	1		;blocks per cluster, BlocksPerCluster is a byte
FATStartL		rs.l	1		;first FAT block, FATStartBlock is a word
ExUpper			rs.l	1		;up-case table in memory, 0: built-in rules
RegStart		rs.l	1		;start block given to RegisterPartition, in the
						;row's blocks; UnregisterPartition passes it back
ExamSizeHi		rs.l	1		;full size of the last entry given by GiveFileInfo
ExamSizeLo		rs.l	1
WantedName		rs.l	1		;name component ReadWanted looks for, or 0
WantedStart		rs.l	1		;name component the units below belong to, or 0
WantedCount		rs.w	1		;its UTF-16 units
WantedOff		rs.b	104		;byte offset of each unit, -1 for a low surrogate
WantedUp		rs.b	208		;each unit in upper case
WantedHash		rs.w	1		;its exFAT NameHash as on disk
WantedLen		rs.w	1		;its units, 0: no search by hash
ExOnlyLen		rs.w	1		;WantedLen while ReadXMSDEx() skips other names
ExUpperSize		rs.l	1		;bytes allocated at ExUpper
ExRanges		rs.w	1		;up-case ranges behind the first 512 units
ExUpcaseSum		rs.l	1		;TableChecksum of the up-case table
EscChar			rs.b	1		;escape character of names, 0 for none, Control n
			rs.b	1		;unused
ExCarryNum		rs.w	1		;entries in ExCarryBuf a new exFAT set takes over
ExCarryBuf		rs.b	512		;entries of a set behind its names, 16 * 32 bytes
SeekFirst		rs.l	1		;first cluster of the file SeekMarks belong to
SeekCount		rs.w	1		;valid entries in SeekMarks
SeekShift		rs.w	1		;the marks are 1 << SeekShift clusters apart
SeekMarks		rs.l	32		;clusters 1, 2, .. << SeekShift of the file
LastDosError		rs.w	1		;the last error a packet returned, for debug95

;total size
VarsSizeof		rs.b	0

;*** Summary of parse_debug95.py, formats described there ***

;@show dec	Device		unit = UnitNumber
;@show bytes	Device		block size = BlockSize
;@show bytes	Device		sector size = PhysSize
;@show hex	Device		open flags = DeviceFlags
;@show flags	Device		features = CmdFlags
;@show enum	Partition	type = FATType
;@show id	Partition	DosType = DosType
;@show enum	Partition	number = PartitionNum
;@show dec	Partition	first block = FirstBlock
;@show dec	Partition	blocks = TotalBlocks
;@show bytes	Partition	size = TotalBlocks*BlockSize
;@show bytes	Partition	cluster size = ClusterSize
;@show yesno	Partition	mounted by another handler = PartClaimed
;@show text	Volume		name = LastVolName
;@show hex	Volume		serial number = SerialNum
;@show id	Volume		disk type = DiskType
;@show enum	Volume		state = DiskState
;@show yesno	Volume		dirty flag in use = DirtyReady
;@show yesno	Volume		mounted clean = DirtyEligible
;@show bytes	Volume		free = FreeClusters*ClusterSize
;@show yesno	Volume		write locked = SoftLocked
;@show dec	Activity	open locks = NumLocks
;@show dec	Activity	inhibit count = InhibitNest
;@show dec	Activity	buffers = NumBuffers
;@show yesno	Names		[unicode] table = CodePage
;@show yesno	Names		[oem] table = OemPage
;@show text	Names		escape character = EscChar
;@show yesno	Names		volume up-case table = ExUpper
;@show doserr	Errors		last DOS error = LastDosError
;@show ioerr	Errors		last read = LastReadError
;@show dec	Errors		last block read = LastReadBlock
;@show dec	Errors		failed reads = ReadFailures
;@show yesno	Errors		write fault = WriteFault
