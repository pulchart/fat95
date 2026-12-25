# lsfsres - FileSystem.resource entry lister

`lsfsres` lists every entry in `FileSystem.resource`: DosType, version, SegList address, and handler name. A `[ROM]` / `[RAM]` tag shows whether the handler lives in Kickstart ROM or was loaded from disk.

A listing longer than the window pauses with `-- more --`; any key shows the next screenful, `Q` stops. Redirected output (`lsfsres >SER:`, `>file`) scrolls without pausing.

**Use cases**:
- Confirm a ROM-resident filesystem (e.g. fat95 baked into a Kickstart  bundle) registered itself at boot.
- Spot whether a mounted volume is using the ROM copy or a disk copy of a handler.

## Usage

```
lsfsres

; or forward via serial line
lsfsres >SER:
```

## Examples

### fat95 loaded from `L:`

```
 #: DosType   ascii    Version  Patch SegList  Loc     Name
-----------------------------------------------------------
 1: 464154FF (FAT.)    3.24     0190  4044D374 [RAM]   fat95 3.24 (07.06.2026) [68020]
 2: 50445303 (PDS.)    20.0     0180  00E3DDD4 [ROM]   pfs3aio
 3: 50465303 (PFS.)    20.0     0180  00E3DDD4 [ROM]   pfs3aio
 4: 50445301 (PDS.)    20.0     0180  00E3DDD4 [ROM]   pfs3aio
 5: 50465301 (PFS.)    20.0     0180  00E3DDD4 [ROM]   pfs3aio
 6: 444F5307 (DOS.)    47.4     0000  D1F90000 [RAM]   filesysres 47.4 (16.1.2021)
 7: 444F5306 (DOS.)    47.4     0000  D2610000 [RAM]   filesysres 47.4 (16.1.2021)
 8: 444F5305 (DOS.)    47.4     0000  D2C90000 [RAM]   filesysres 47.4 (16.1.2021)
 9: 444F5304 (DOS.)    47.4     0000  D3310000 [RAM]   filesysres 47.4 (16.1.2021)
10: 444F5303 (DOS.)    47.4     0000  D3990000 [RAM]   filesysres 47.4 (16.1.2021)
11: 444F5302 (DOS.)    47.4     0000  D0990000 [RAM]   filesysres 47.4 (16.1.2021)
12: 444F5301 (DOS.)    47.4     0000  00000000 [RAM]   filesysres 47.4 (16.1.2021)
13: 554E4901 (UNI.)    0.0      0008  7C994110 [RAM]   filesysres 47.4 (16.1.2021)
-----------------------------------------------------------
Total: 13 entries in FileSystem.resource.
```

### fat95 baked into Kickstart ROM

fat95 3.22 added cold-boot registration of `FAT\0`..`FAT\8` (the DosType-byte scheme); 3.24 added `464154FF` (the device-name scheme). From 3.24 on that is ten fat95 entries, all sharing the same handler code (same `Loc`). ROM registration was broken before 3.22, so prior ROM builds still fall back to `L:fat95` (RAM). fat95 4.1 registers `FAT\0`..`FAT\12`, one per partition index up to 11. fat95 6.0 also registers `EXF\0`..`EXF\12` and `455846FF`, the same for exFAT.

```
 #: DosType   ascii    Version  Patch SegList  Loc     Name
-----------------------------------------------------------
 1: 464154FF (FAT.)    3.24     0190  00E4CB14 [ROM]   fat95 3.24 (07.06.2026) [68020]
 2: 46415408 (FAT.)    3.24     0190  00E4CB14 [ROM]   fat95 3.24 (07.06.2026) [68020]
 3: 46415407 (FAT.)    3.24     0190  00E4CB14 [ROM]   fat95 3.24 (07.06.2026) [68020]
 4: 46415406 (FAT.)    3.24     0190  00E4CB14 [ROM]   fat95 3.24 (07.06.2026) [68020]
 5: 46415405 (FAT.)    3.24     0190  00E4CB14 [ROM]   fat95 3.24 (07.06.2026) [68020]
 6: 46415404 (FAT.)    3.24     0190  00E4CB14 [ROM]   fat95 3.24 (07.06.2026) [68020]
 7: 46415403 (FAT.)    3.24     0190  00E4CB14 [ROM]   fat95 3.24 (07.06.2026) [68020]
 8: 46415402 (FAT.)    3.24     0190  00E4CB14 [ROM]   fat95 3.24 (07.06.2026) [68020]
 9: 46415401 (FAT.)    3.24     0190  00E4CB14 [ROM]   fat95 3.24 (07.06.2026) [68020]
10: 46415400 (FAT.)    3.24     0190  00E4CB14 [ROM]   fat95 3.24 (07.06.2026) [68020]
11: 50445303 (PDS.)    20.0     0180  00E3DDD4 [ROM]   pfs3aio
12: 50465303 (PFS.)    20.0     0180  00E3DDD4 [ROM]   pfs3aio
13: 50445301 (PDS.)    20.0     0180  00E3DDD4 [ROM]   pfs3aio
14: 50465301 (PFS.)    20.0     0180  00E3DDD4 [ROM]   pfs3aio
15: 444F5307 (DOS.)    47.4     0000  D2590000 [RAM]   filesysres 47.4 (16.1.2021)
16: 444F5306 (DOS.)    47.4     0000  D2C10000 [RAM]   filesysres 47.4 (16.1.2021)
17: 444F5305 (DOS.)    47.4     0000  D3290000 [RAM]   filesysres 47.4 (16.1.2021)
18: 444F5304 (DOS.)    47.4     0000  D3910000 [RAM]   filesysres 47.4 (16.1.2021)
19: 444F5303 (DOS.)    47.4     0000  D3F90000 [RAM]   filesysres 47.4 (16.1.2021)
20: 444F5302 (DOS.)    47.4     0000  D0F90000 [RAM]   filesysres 47.4 (16.1.2021)
21: 444F5301 (DOS.)    47.4     0000  00000000 [RAM]   filesysres 47.4 (16.1.2021)
22: 554E4901 (UNI.)    0.0      0008  7C994110 [RAM]   filesysres 47.4 (16.1.2021)
-----------------------------------------------------------
Total: 22 entries in FileSystem.resource.
```

**Reading the fat95 entries**:
All ten fat95 entries above point to the same handler code (same `SegList` / `Loc`). They differ only in DosType, which is how AmigaOS matches a mountlist to a handler:
- `46415400`..`46415408` (`FAT\0`..`FAT\8`; up to `4641540C`, `FAT\12`, from fat95 4.1) serve the **DosType-byte** partition scheme: one entry per partition number you might mount.
- `464154FF` serves the **device-name** scheme: a single entry that covers every partition, because the partition comes from the device name instead of the DosType.

So a setup that uses only the device-name scheme needs just the one `464154FF` entry, no matter how many partitions are mounted. See [Partition Selection](../README.md#partition-selection).
