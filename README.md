# FAT12/16/32/exFAT filesystem handler for AmigaOS.

Based on Torsten Jager's fat95 v3.18 (Aminet: [disk/misc/fat95.lha](https://aminet.net/package/disk/misc/fat95)).

## fat95 handler

**Download** at GitHub [Releases](https://github.com/pulchart/fat95/releases)

**Purpose**

"fat95" is a DOS handler to mount and use FAT12/16/32/exFAT volumes just as if they were AMIGA volumes.

**Personal Note**

Improvements to this handler are developed in my free time. If you'd like to support ongoing maintenance and experimentation, you can do so on [Ko-fi](https://ko-fi.com/jaroslavpulchart).

**Community Links**

- **English Amiga Forum Thread:** [Discussion Thread](https://eab.abime.net/showthread.php?t=121575) user questions and troubleshooting.
- **Aminet fat95 Advanced Search:** [FAT95 releases (m68k, AmigaOS)](https://aminet.net/search?type=advanced&name=fat95&q_path=AND&path%5B%5D=disk%2Fmisc&q_date=AND&o_date=equal&date=&q_desc=AND&desc=&q_readme=AND&readme=&q_content=AND&content=&q_arch=AND&arch%5B%5D=m68k-amigaos&search=search) shows all fat95 packages.

**System Requirements**

* Every AMIGA, OS 1.3+ (OS 2.0+ for full functionality)
* A suitable device file for low level disk access, like the
  mfm.device for floppies, compactflash.device for CF in PCMCIA.
* `ptable.library` v2 (in ROM or `LIBS:`) for whole-disk auto-detect
  mounts of MBR/GPT cards. Mountlist entries that give explicit
  geometry, and unpartitioned (superfloppy) volumes, do not need it.

**Features**

* Workbench and applications support
* Diskchange autosense
* Format type autosense: FAT12, FAT16, FAT32 and exFAT
* MBR and GPT partition table support
* Simple LINUX style partition selection or manual definition
* Up to 4 GBytes of partition size for FAT16
* Large harddisk support via TD64 or direct SCSI
* exFAT with AmigaDOS attributes, large files and fine time stamping
* Long filenames (up to 104 chars for now)
* Characters outside the code page as escapes such as `^880`, see [File Names](#file-names)
* Inquiry, read, write, and maintenance access
* Built-in error check utility
* Disk formatting using the OS 2.0+ format command
* MS-DOS 8.3 downward compatibility
* User definable language and code page
* Date range Jan 1st, 1980 through Dec 31st, 2107
* Extended datestamp support: creation date and time, last accessed date
  (readable as file comment text; off by default, Control `"+d+D"` enables)
* Volume serial number as name for unnamed volumes
* Automatic directory optimization
* Written entirely in assembly language

## Release Notes

See [docs/changes.md](docs/changes.md) for release news and history.

## Documentation Included

- This README documents the filesystem handler.
- [Release notes](docs/changes.md) and original fat95 history.
- [dd](docs/dd.md) raw block transfer tool.
- [lsfsres](docs/lsfsres.md) FileSystem.resource lister.

## Installation

**Introduction**

Installing disk drives under AmigaOS requires *two* components:

1. A **hardware driver** that provides block-level access to the drive. This can be part of the Kickstart ROM (e.g., `trackdisk.device`) or a separate file (e.g., `Devs:compactflash.device`).
2. A **filesystem handler** that manages partitions, directories, and files. The standard filesystem is in ROM. Others, like fat95, are files in the `L:` drawer.

These two components are connected via a **mountlist** - a configuration file that tells AmigaOS how to mount the drive.

**Installation**

- Double-click `Install`. It detects the CPU tier, copies `L:fat95` and `ptable.library` (small variant, full in Expert mode), writes the chosen language into `L:fat95`, and offers the tools and the floppy mountlists `MS0` and `MS1`. Needs Installer 43.3 or newer.

  In Expert mode it also adds a `LoadModule L:fat95` line at the top of `S:User-Startup`. cfd and fat95 share one `LoadModule` line. Adapt that line to your system as needed.

  I recommend putting fat95 and `ptable.library` in ROM as resident modules instead of `LoadModule`.

- Double-click `Language` to change the language of an installed `L:fat95`.

By hand:

1. Copy `l/<tier>/fat95` to `L:fat95` (see [CPU tiers](#cpu-tiers)).
2. Copy `libs/<small|full>/<68000|68020>/ptable.library` to `LIBS:`.
3. Set the language: `l/install95 WRITE locale/<language>`. Languages: english, cestina, dansk, deutsch, espanol, francais, greek, italiano, magyar, nederlands, norsk, polski, portugues, russian, svenska, turkce.
   `l/install95 READ <file>` saves the language of `L:fat95` into a file, `HANDLER <file>` works on another fat95 file than `L:fat95`.
4. Optional: copy mountlists from `DOSDrivers/` to `DEVS:DOSDrivers/` (mount at boot) or `SYS:Storage/DOSDrivers/` (mount by hand):
   - `MS0`/`MS1` - FAT-formatted PC DD 720k floppy (mfm.device)
   - `CF0` - FAT partition on CompactFlash in PCMCIA slot (compactflash.device), supports MBR and GPT
   For custom configurations, see the [Mountlist Configuration](#mountlist-configuration) section.

### CPU tiers

fat95 4.0+ ships as three CPU tiers. Copy the one that matches your CPU to `L:fat95`:

| Tier | File | Target |
|------|------|--------|
| 68080 | `l/68080/fat95` | any board with an Apollo core 68080 |
| 68020+ | `l/68020/fat95` | A1200 stock + any 68020 / 030 / 040 / 060 accelerator |
| 68000  | `l/68000/fat95` | stock A500 / A600 / A1000 / A2000 / CDTV |

All three tiers are functionally identical. The 68020+ tier is slightly smaller and uses native 32-bit `mulu.l` / `divul.l` / `bfffo`; the 68000 tier falls back to library routines and is the only version that is safe to run on a plain 68000.

The 68080 tier runs only on an Apollo core 68080.

You can confirm which tier you have loaded by reading the `$VER:` string:

```
version fat95 full
fat95 x.y (dd.mm.yyyy)
[68080]
```

## Mountlist Configuration

### Device Driver Settings

First, the name of the driver:

```
Device = scsi.device
```

That's the one responsible for the Amiga's internal IDE or SCSI port. Usually, multiple drives can be connected to such a port. Therefore, we need to state which one we want:

```
Unit = 1
```

This is the "slave" IDE drive (e.g., a ZIP drive). The "master" harddisk has number 0. For drivers with a single drive only, it is also 0.

```
Flags = 0
```

Some drivers allow special settings to be made via this one. Most cases, that 0 is enough.

```
BufMemType = 1
MaxTransfer = 0x20000
Mask = 0xfffffffe
```

For the (unpatched) A1200 ROM scsi.device. Or if driver doesn't need them, simply discard.

### File System Settings

```
Filesystem = l:fat95
```

AmigaOS wants the full path here.

```
StackSize = 4096
```

Reserve that many bytes for temporary data. State too few, and "mysterious" crashes will happen.

```
GlobVec = -1
```

fat95 is assembly language written, so -1.

```
Buffers = 200
```

Hold that many blocks of 512 bytes each in memory. More = Faster = Less memory available.

### Control Options

```
Control = "+s"
```

Available options:

| Option | Description | Default |
|--------|-------------|---------|
| `+` | Turn ON the following options | - |
| `-` | Turn OFF the following options | - |
| `s` | Force direct SCSI reads/writes (for >4GB disks) | OFF |
| `d` | Display extra datestamp info as file comments | OFF |
| `D` | Record "last accessed" date on file reads | OFF |
| `l` | Show 8.3 filenames lowercase (e.g., "test.txt") | OFF |
| `L` | Show 8.3 filenames with uppercase initial (e.g., "Test.txt") | OFF |
| `q` | Quiet: never open error requesters (read/write/reinsert windows); errors are reported to the caller instead. Recommended for hot-plugged removable media | OFF |
| `m` | Mount used: claim a partition even when another handler already serves it (normally such a mount is refused, see below). Two handlers then cache the same volume: reading mostly works, any write corrupts it, so this is strictly at your own risk | OFF |
| `+n<char>` | Escape character of long names, one of ^ % ! $, the at sign and the backquote, for example `+n%` | `^` |
| `-n` | No escapes: characters outside the code page show as `_`, and names that differ only there look alike | escapes on |
| `e` | exFAT volumes, experimental, see [exFAT](#exfat) | ON |

A partition another handler already serves is refused on the auto-detect path: the mount fails and accesses report `object is in use` (error 202) instead of starting a second handler on the same volume, which corrupts it on write. The `m` option overrides the refusal for its own mountlist; the extra mount is then listed as its own `partition.resource` row next to the owner's.

Regardless of `q`, no requester is opened once the handler has been asked to quit (`ACTION_DIE`), so an unmount can never stall behind a window.
Asked to quit (`ACTION_DIE`), the handler declines while a lock or an open file still holds the volume, or while it is inhibited, and stays in service; a locked volume cannot be given up because its node has to stay in the DOS list for the lock to remain valid. With nothing holding it, it releases the volume and exits.

### Startup Options

```
Activate = 1
```

Start immediately instead of on first access.

## Partition Selection

fat95 supports both **MBR** and **GPT** partition tables with automatic detection.

### Automatic Partition Search (Recommended)

```
LowCyl = 0              /* Enable auto search */

BlockSize = 512         /* Required by Mount command */
HighCyl = 1
BlocksPerTrack = 1
Surfaces = 1
```

**Choosing which partition to mount**

There are two ways to tell fat95 which partition a mount should use. Both work, and you can use them at the same time on one system. Each mountlist picks its way by its **DosType** value, so use whichever you like.

*Option A: DosType byte (`FAT\<n>` or `EXF\<n>`)*

The partition selector is the last byte of the DosType. The device name can be anything you like.

| Partition | FAT DosType | exFAT DosType | Description |
|-----------|-------------|---------------|-------------|
| none | `FAT\0` (0x46415400) | `EXF\0` (0x45584600) | Floppies only |
| 0 | `FAT\1` (0x46415401) | `EXF\1` (0x45584601) | First MBR primary or GPT entry |
| 1 | `FAT\2` (0x46415402) | `EXF\2` (0x45584602) | |
| 2 | `FAT\3` (0x46415403) | `EXF\3` (0x45584603) | |
| 3 | `FAT\4` (0x46415404) | `EXF\4` (0x45584604) | Last MBR primary |
| 4 | `FAT\5` (0x46415405) | `EXF\5` (0x45584605) | First MBR logical drive |
| 5 | `FAT\6` (0x46415406) | `EXF\6` (0x45584606) | etc. |

Both DosTypes mount FAT and exFAT volumes. They differ only in what Format writes, see [Formatting](#formatting).

*Option B: device name suffix*

Use DosType `0x464154FF` (`FAT\$ff`), or `0x455846FF` (`EXF\$ff`) for a drive Format should make exFAT, for **every** mount, and the number at the end of the device name picks the partition. The number is 0-based, like `DF0:` and `HD0:`:

| Device name | DosType | Mounts |
|-------------|---------|--------|
| `CF0:` | 0x464154FF | Partition 0: first MBR primary or GPT entry |
| `CF3:` | 0x464154FF | Partition 3: last MBR primary |
| `CF4:` | 0x464154FF | Partition 4: first MBR logical drive |
| `CF:` (no number) | 0x464154FF | Partition 0 (default) |

The partition number is its place in the partition table, as `lsptres` shows in its `Part` column: MBR primary slots 0 to 3, logical drives from 4 whichever slot holds the extended partition (only one is read; ptable.library 2.1), GPT entry number. A slot that is empty, not FAT, or holds the extended partition has no drive: its number is skipped, and mounting it fails.

| MBR slot | Content | Device name | DosType byte |
|----------|---------|-------------|--------------|
| 0 | FAT primary | `CF0:` | `FAT\1` |
| 1 | extended | none | none |
| 2, 3 | empty | none | none |
| in slot 1 | 1st, 2nd FAT logical drive | `CF4:`, `CF5:` | `FAT\5`, `FAT\6` |

**Limits** (ptable.library 2.3): partition numbers go up to 99 (`CF99:`, `FAT\100`). A higher number, or one past the card's last partition, fails the mount.

The whole trailing digit run is read as one decimal number. To mount several partitions from one card, copy the mountlist to `CF0`, `CF1`, `CF4`. The DosType stays the same; only the leading device name differs.

Because every FAT mount uses the same DosType (`0x464154FF`), fat95 needs only one entry in `FileSystem.resource`, no matter how many partitions you mount. With the DosType-byte way each distinct `FAT\<n>` you use needs its own `FileSystem.resource` entry (and when fat95 is ROM-resident it registers `FAT\0`..`FAT\12` and `EXF\0`..`EXF\12`, one entry each, plus `FAT\$ff` and `EXF\$ff`, at boot). One entry instead of many means a little less memory and a shorter resource list. You can see the entries with the [`lsfsres`](docs/lsfsres.md) tool.

*Floppies and other unpartitioned media* behave identically under both schemes: the whole disk is mounted as one FAT volume and the partition selector is ignored (the physical drive is chosen by `Unit=`). A floppy mountlist using either DosType mounts the same way.

**Recognized partition types:**

For MBR disks, fat95 recognizes these partition types:

| Type | Description |
|------|-------------|
| 0x01 | FAT12 |
| 0x04 | FAT16, < 32 MB |
| 0x06 | FAT16, >= 32 MB |
| 0x0B | FAT32 |
| 0x0C | FAT32, LBA |
| 0x0E | FAT16, LBA |
| 0x07 | NTFS/exFAT type ID: mounted if the volume is FAT or exFAT (ptable.library 2.3) |
| 0x05, 0x0F, 0x85 | Extended partition: FAT logical drives inside are found (ptable.library 2.1) |

For GPT disks, fat95 considers only partition entries whose **type GUID** is one of the following:

| Type GUID | Description |
|-----------|-------------|
| `EBD0A0A2-B9E5-4433-87C0-68B6B72699C7` | Microsoft Basic Data |
| `C12A7328-F81F-11D2-BA4B-00A0C93EC93B` | EFI System Partition |

Other GPT entries (Windows Recovery, Linux filesystems, unused slots, etc.) are skipped when assigning FAT\1, FAT\2, …

**GPT vs MBR Detection**

fat95 automatically detects the partition table type:
1. Reads block 0 (MBR)
2. Checks for protective MBR (partition type 0xEE)
3. If found, reads GPT header at LBA 1 and scans GPT entries
4. Otherwise, parses standard MBR partition table

### Manual Partition Definition

For special cases like damaged partition tables:

```
BlockSize = 512
DosType = 0x46415401

BlocksPerTrack = 1
Surfaces = 1
LowCyl = <StartBlockNumber>
HighCyl = <LastBlock>
```

## Mounting the Drive

### Complete Mountlist Example

Two options based on DosType, both mount partition 0, the first MBR primary or GPT entry (see [Partition Selection](#partition-selection)).

```
CF0:
    FileSystem     = L:fat95
    Device         = compactflash.device
    Unit           = 0
    Flags          = 0
    LowCyl         = 0 /* Auto partition search */
    HighCyl        = 1
    Surfaces       = 1
    BlocksPerTrack = 1
    BlockSize      = 512
    Buffers        = 200
    BufMemType     = 1
    MaxTransfer    = 0x1FE00
    Mask           = 0xFFFFFFFE
    StackSize      = 4096
    Priority       = 5
    GlobVec        = -1

    /* Keep exactly one of the two DosType lines below. */

    /* Option A: DosType byte (FAT\<n>): FAT\1 = partition 0 */
    DosType        = 0x46415401

    /* Option B: device name suffix: CF0 = partition 0 */
    DosType        = 0x464154FF

    Activate       = 1
```

For devices with more than one FAT partition:

- Option A: copy the mountlist and change `DosType` to `0x46415402` (FAT\2), `0x46415403` (FAT\3), and so on, matching the table in [Partition Selection](#partition-selection).
- Option B: copy the mountlist to `CF1`, `CF4`, ... and keep `DosType = 0x464154FF`. The number on the device name picks the partition.

The `FileSystem = l:fat95` line stays in every copy. AmigaOS `Mount` needs it even when fat95 is already in ROM, because the `FileSystem.resource` auto-lookup only fires on the auto-mount path, not on text-file DOSDrivers.

### Method A: Shell Command

```
mount CF0:
```

### Method B: Workbench Icon

1. Create project icon `CF0.info`
2. Enter `c:mount` as the default tool
3. Double click the icon

### Method C: Auto-mount at Boot

Copy both `CF0` and `CF0.info` to `DEVS:DOSDrivers`

### Method D: OS 1.3 (MountList file)

Edit `DEVS:MountList` and append:

```
CF0:
    Device = scsi.device
    /* ... other entries ... */
```

Then mount with:

```
mount CF0:
```

## Formatting

Use the AmigaOS Format command, for example `Format DRIVE CF0: NAME Data QUICK`. The DosType and what the drive holds decide what Format writes:

| DosType | Empty or FAT drive | exFAT drive |
|---|---|---|
| `FAT\<n>`, `FAT\$ff` | FAT | exFAT |
| `EXF\<n>`, `EXF\$ff` | exFAT | exFAT |

With exFAT off, Control `-e`, an `EXF` DosType fails with error 236, not implemented, and a `FAT` DosType turns an exFAT drive into FAT.

FAT takes its type and cluster size from the volume size:

| Volume size | Type | Cluster size |
|---|---|---|
| below 16 MBytes | FAT12 | smallest that fits |
| below 1 GByte | FAT16 | smallest that fits |
| up to 8 GBytes | FAT32 | 4 KBytes |
| up to 16 GBytes | FAT32 | 8 KBytes |
| up to 32 GBytes | FAT32 | 16 KBytes |
| above 32 GBytes | FAT32 | 32 KBytes |

QUICK keeps the type and cluster size of a FAT volume.

exFAT clusters:

| Volume size | Cluster size |
|---|---|
| up to 256 MBytes | 4 KBytes |
| up to 32 GBytes | 32 KBytes |
| above 32 GBytes | 128 KBytes |

## Special Features

fat95 takes special commands from file comments, for example `filenote CF0:anyfile "!scandisk"`.

| Command | Function | FAT12/16/32 | exFAT |
|---|---|---|---|
| `!scandisk` | Recovers lost files and fixes disk errors | yes | no |
| `!erase` | Overwrites deleted files with zeroes (unrecoverable delete), uses the CompactFlash built-in erase when available | yes | yes |
| `!control -dD` | Changes configuration options at runtime | yes | yes |
| `!file` | Turns a directory into a file that holds the directory blocks | yes | no |
| `!dir` | Turns a file into an empty directory | yes | no |

`!scandisk` and `!erase` can be aborted with `<ESC>`.

## exFAT

The fat95 handler now understands the exFAT filesystem. The support is experimental. Control `-e` turns the detection off, and an exFAT volume then shows as not a DOS disk.

exFAT volumes mount on a whole disk or on a partition (MBR type 07, GPT basic data), and partitions need `ptable.library` 2.3 or newer. The DosType picks the partition as in [Partition Selection](#partition-selection). Both DosTypes, `FAT\<n>` and `EXF\<n>`, mount FAT and exFAT volumes. What Format writes is in [Formatting](#formatting).

### What works

* Reading, writing, creating, deleting, renaming, directories, relabeling
* Volumes up to 2 TBytes, and up to 16 TBytes on disks with 4096-byte sectors
* Change and creation times keep their ticks (1/50 second) in the 10 ms fields of exFAT.
* Names with characters exFAT does not allow, `" * < > ? \ |` and control characters, are refused with error 210, object name invalid. A file that already has such a name opens and can be renamed.
* Entries fat95 does not know, such as vendor extensions of other systems, are kept on rename, and a delete frees their clusters. A rename to a name too long to fit beside them fails with error 210, object name invalid.

### Protection bits, comments and owners

Protection bits the attributes cannot hold, comments up to 79 characters and owners (ACTION_SET_OWNER) go to vendor extension entries with the GUID c4fc05ee-196d-4d94-a76e-eb80c43987df.

* Only files that need them get them, and they go when no longer needed.
* Hidden, pure, archive and read only, which is no writing and no deleting, stay in the attributes, so changes made by other systems show. The d bit allows deleting and the w bit writing, also when read only is set.
* Rename keeps the entries, MODE_NEWFILE starts the file without them.
* A comment that does not fit beside other entries of the file fails with error 220, comment too big.
* A comment that starts with `!` and a command word stays a command (see [Special Features](#special-features)).

Each entry is 32 bytes. Kind 0 always comes first, kinds 1 to 7 follow only for a comment.

| Bytes | Kind 0 | Kinds 1 to 7 |
|---|---|---|
| 0 | E0h, vendor extension | E0h, vendor extension |
| 1 | 0, flags | 0, flags |
| 2 to 17 | GUID | GUID |
| 18 | 0, the kind | 1 to 7, the kind |
| 19 to 22 | protection bits, little-endian long | comment bytes |
| 23 and 24 | UID, little-endian word | comment bytes |
| 25 and 26 | GID, little-endian word | comment bytes |
| 27 | comment length | comment bytes |
| 28 to 31 | 0 | comment bytes |

The GUID is stored as `ee 05 fc c4 6d 19 94 4d a7 6e eb 80 c4 39 87 df`. Kind 1 holds comment bytes 1 to 13, kind 2 bytes 14 to 26 and so on.

### Files above 4 GBytes

| Packets | Behaviour |
|---|---|
| ACTION_READ, ACTION_WRITE | continue past 4 GBytes, with or without 64-bit packets |
| ACTION_SEEK, ACTION_SET_FILE_SIZE | signed 32-bit offsets from beginning, current position or end, and fail when the result does not fit 32 bits. ACTION_SEEK returns the low 32 bits of the old position |
| Examine without the 64-bit packets | shows 4 GBytes - 1 |
| ACTION_CHANGE_FILE_POSITION64, ACTION_GET_FILE_POSITION64, ACTION_CHANGE_FILE_SIZE64, ACTION_GET_FILE_SIZE64 (8001 to 8004) | reach every position and size exactly, on exFAT only |
| ACTION_EXAMINE_OBJECT64, ACTION_EXAMINE_NEXT64, ACTION_EXAMINE_FH64 (26408 to 26410, the MorphOS and AROS packets) | return the full size, on exFAT only |

### Limits

* Names have up to 104 characters, escapes included (see [File Names](#file-names)).
* Time stamps are local time, the time zone fields are ignored and written as not valid.
* A volume whose up-case table is missing, unreadable or malformed mounts read only.
* The boot sector check covers the file system name, the volume size, the cluster heap and the root directory. The boot region checksum, the file system revision and the number of FATs are not checked, so fat95 also mounts a volume that fsck.exfat rejects for one of them.
* On a volume with a second FAT (TexFAT) only the active FAT is kept current.
* `!scandisk`, `!file` and `!dir` do not work (see [Special Features](#special-features)).

The exFAT code was inspired by ChaN's [FatFs](https://elm-chan.org/fsw/ff/).

## File Names

Long names hold up to 104 characters, converted with the code page of the language file. A character outside the code page shows as `^` and its code point in base 32, for example `^880` for U+0100, and typing it creates that character. A `^` that would read as an escape shows as `^^` and typing `^^` gives one `^` character.

The `n` Control option chooses another escape character, `+n%` the `%` of fat95 4.2, or turns escapes off with `-n`, see [Control Options](#control-options).

## Troubleshooting

**Report issues at:** https://github.com/pulchart/fat95/issues

**Q: "object not found" when mounting?**

A: Check the `Device =`, `Unit =` and `Flags =` entries.

**Debug tool:**

```
debug95 CF0: RAM:cf0.dump
```

Writes the internal state of fat95 for a volume to a file. See [Debug95](#debug95).

### Mount Scans and Dirty Volumes

* A FAT32 allocation table can be large (8MB for an 8GB partition); fat95 caches only part of it to save memory.
* Clean FAT32 volumes with a valid saved free-space count skip the mount scan. Otherwise, fat95 recalculates free space while reporting "volume is validating".
* fat95 marks FAT16/FAT32 volumes dirty before writing. Volumes mounted clean can return to clean after scanning finishes and pending writes flush successfully.
* Volumes mounted dirty remain dirty. Recalculating free space does not repair disk errors.
* Write or flush errors block further writes until remount.
* FAT12 has no dirty flag.

### Disk Status Meanings

Fat95 reports different disk statuses depending on what it finds:

| Status | ID | Icon | Meaning |
|--------|----|------|---------|
| **Mounted** | `ID_DOS` | `Volume name` | FAT partition found and mounted successfully |
| **Uninitialized** | `ID_NDOS` | `CF0:NDOS` or `CF0:Uninitialized` | Disk present but not FAT format (e.g., RDB, PFS, SFS, FFS) or bad MBR partition table |
| **No Disk** | `ID_NONE` | (none) | No media inserted OR requested partition doesn't exist |
| **Unreadable** | `ID_BAD` | `CF0:BAD` | Disk read error or hardware failure |
| **Busy** | `ID_BUSY` | `CF0:BUSY` | Handler is inhibited (via `INHIBIT` command) |

**Partition specific behavior**

When you have multiple mount points (e.g., FAT\1, FAT\2, FAT\3) and insert a disk:

| Scenario | FAT\1 | FAT\2 | FAT\3 |
|----------|-------|-------|-------|
| 3-partition FAT disk | Mounted | Mounted | Mounted |
| 1-partition FAT disk | Mounted | No Disk | No Disk |
| RDB/PFS/SFS disk | Uninitialized | No Disk | No Disk |
| No disk inserted | No Disk | No Disk | No Disk |

This behavior ensures:
- **FAT\1** correctly shows "Uninitialized" for foreign formats (disk present, wrong type)
- **FAT\2, FAT\3, etc.** correctly show "No Disk" when the requested partition doesn't exist

The exact status shown may depend on the order of disk insertion and reinsertion.

## Tools Included

| Tool | Description |
|------|-------------|
| `l/fat95` | FAT95 filesystem handler |
| `l/install95` | Locale installer (read/write locale files) |
| `c/dd` | Raw block transfer tool |
| `c/debug95` | Debug information tool |
| `c/SetFileSize` | File size modification utility |
| `c/boot95` | Boot partition creation tool |
| `c/lsfsres` | FileSystem.resource entry lister |
| `c/lsptres` | partition.resource entry lister (from ptable.library) |
| `libs/<small|full>/<cpu>/ptable.library` | partition scan/automount library, bundled |

`ptable.library` and `lsptres` are built from the companion [amigaos-ptable](https://github.com/pulchart/amigaos-ptable) repo and bundled here so whole-disk auto-detect works without a separate install; `lsptres` lists `partition.resource` (the partition-side companion to `lsfsres`).

### dd

Raw block transfer tool. See [docs/dd.md](docs/dd.md) for more details.

### Debug95

Writes the internal state of fat95 for a volume to a file, for example for a bug report. See [docs/debug95.md](docs/debug95.md) for more details.
```
debug95 CF0: RAM:cf0.dump
```

### boot95

Booting from FAT Partition
```
boot95 CF0:
```

This installs an Amiga automount sequence in the unused area between the MBR and first partition (~30KB). Requires fat95 in `L:` drawer.

**Caution:** Overwrites existing Amiga style partitioning info.

### lsfsres

Lists `FileSystem.resource` entries. See [docs/lsfsres.md](docs/lsfsres.md) for more details.

### lsptres

Lists `partition.resource` entries (bundled from ptable.library). The partition-side companion to `lsfsres`.

## Building

See [docs/building.md](docs/building.md).

## License

GNU LGPL v2.1
