# fat95 test inventory

Generated from the docstrings and `integration/scenarios.yaml` by `tests/list_tests.py`. Refresh with `make test-list-update`; `test_documented.py` fails when it is stale.

<!-- TESTS:BEGIN -->

### Unit tests

Collected by `unittest discover`, run by `make test` on both CPU tiers.

#### `test_block_io.py`

Block I/O encodes offsets, splits requests and rejects short transfers.

| test | what it guards |
|---|---|
| `test_td64_requests_cross_four_gib` | TD64 preserves the high offset across 4 GiB for 512-4096-byte blocks. |
| `test_td64_large_lba_keeps_all_offset_bits` | Large LBAs retain every high-offset bit instead of wrapping at 4 GiB. |
| `test_maxtransfer_uses_whole_blocks` | Legacy requests round MaxTransfer down and advance the buffer and LBA. |
| `test_short_second_request_fails_whole_transfer` | A short later transfer stops I/O and fails the whole block request. |
| `test_scsi_ten_byte_count_does_not_wrap` | READ10/WRITE10 split 65536 blocks into 65535 and one, retaining the LBA. |

#### `test_clear_paths.py`

Scratch-register clear loops: GetDefVolName and ExamineAll must zero the record they own and nothing past it.

| test | what it guards |
|---|---|
| `test_default_name_clear_loop_preserves_surrounding_bytes` | GetDefVolName clears only up to the longword-rounded end of the record it fills, so the byte past that end keeps its previous value. |
| `test_exall_clears_each_entry_for_short_and_full_records` | ExamineAll zeroes every field of each record it emits, for short and full record types alike, and never writes past the buffer the caller gave it. |
| `test_exall_protection_on_exfat_matches_fat` | ExamineAll gives an exFAT directory and an exFAT file of 4 Gbyte or more the protection bits of their attributes, as on FAT. |

#### `test_contracts.py`

Behaviour contracts for the FAT32 fast mount, observed through the device.

| test | what it guards |
|---|---|
| `test_c1_read_only_session_writes_nothing` | C1: mounting, reading the FAT and closing again issues no write at all, so a read-only session cannot wear or corrupt the card. |
| `test_c2_usable_count_skips_the_fat` | C2: a usable stored free-cluster count mounts the volume validated with no background job, which is what the fast mount is for. |
| `test_c3_unusable_count_falls_back_to_the_scan` | C3: a stored count of 0xffffffff means unknown, so the mount stays validating and schedules the scan instead of trusting it. |
| `test_c4_durable_marker_precedes_every_metadata_write` | C4: the durable 'counts are not valid' marker reaches the card and is flushed before any metadata write, so an interrupted session can never look clean. |
| `test_c5_crash_after_first_write_forces_a_scan` | C5: a card pulled after the first metadata write mounts validating, because the marker is down and the stored count must not be believed. |
| `test_c6_clean_close_restores_the_fast_path` | C6: a clean unmount republishes the count and lifts the marker, so the next mount is validated with no scan. |
| `test_c7_dirty_volume_leaves_dirty` | C7: a volume that arrived dirty is still dirty at close, so the handler never grants a clean state it did not verify itself. |
| `test_c8_write_protected_volume_is_never_written` | C8: with the medium write-protected, publishing a changed free count issues no write. |
| `test_c8_soft_locked_volume_is_never_written` | C8: with the volume soft-locked, publishing a changed free count issues no write. |
| `test_c9_unreadable_marker_is_not_recorded_as_down` | C9: a marker sector that cannot be read is not written, and the next attempt either retries it or fails closed; proceeding as if the marker were down is what it may not do. |
| `test_c9_marker_failure_stops_further_writes` | C9: after a marker failure Ok2Write refuses the volume and an error is recorded, so it cannot keep accepting writes it is unable to invalidate. |
| `test_c9_multiblock_marker_failure_retains_all_pending_blocks` | C9: when the marker fails with two blocks pending, neither block is written and both stay flagged dirty in the buffer, so nothing is silently dropped. |
| `test_c9_strict_no_metadata_while_the_marker_is_not_down` | C9: no pending metadata reaches the card while the marker write is failing. |
| `test_c9_failed_marker_write_is_not_recorded_as_down` | C9: a marker write that failed is not remembered as done, so the next write attempt retries it or fails closed. |
| `test_c9_failed_count_store_leaves_the_card_needing_a_scan` | C9: a free-count store that failed is not recorded as published, so the next mount still scans. |
| `test_c10_failed_fat_read_never_writes_invented_entries` | C10: a FAT window that could not be read is never written back, so a read error cannot push invented 'everything allocated' content onto the card. |
| `test_marker_does_not_recurse_through_a_foreign_dirty_single_buffer` | Own regression, shared-cache marker only: writing the marker evicts a foreign dirty block instead of recursing, the evicted block goes out before the marker, and the metadata goes out last. |
| `test_aborted_scan_does_not_publish_a_partial_count` | Own regression: a scan stopped by a read error does not publish the partial count it had reached. |
| `test_c12_failed_mount_keeps_no_buffers_for_the_next_medium` | C12: a mount that produced no volume writes nothing out and drops both caches, so one card's blocks cannot reach the next one. |
| `test_c12_failed_probe_keeps_no_buffers_for_the_next_medium` | C12: a probe that found no disk writes nothing out and drops both caches. |

#### `test_corrupt.py`

Malformed FAT entries and stale free-space metadata, using assembled routines.

| test | what it guards |
|---|---|
| `test_bad_cluster_and_end_markers_decode_without_following_them` | FAT12/16/32 bad and end markers become negative sentinels, with no I/O. |
| `test_stale_free_count_cannot_spin_on_full_fat` | An allocation scan stops when FAT is full despite FreeClusters claiming space. |
| `test_allocation_watchdog_still_finds_last_available_cluster` | The bounded scan reaches the last data cluster instead of rejecting early. |
| `test_corrupt_append_chain_stops_without_mutating_fat` | Cycles, free/reserved/bad entries and out-of-volume links reject append. |
| `test_valid_append_reaches_free_cluster_after_long_chain` | A valid chain visits every allocated cluster and appends the remaining free one. |
| `test_maximal_valid_chain_reaches_allocation_scan` | A chain using every data cluster reaches disk-full handling, not corruption. |
| `test_fat_read_failure_is_not_an_end_marker` | Missing FAT returns a latched read failure, never stale disk-full status. |
| `test_failed_fat_window_cannot_start_or_extend_a_chain` | Permanent or transient FAT32 lookup failure changes no allocation state. |

#### `test_debug95.py`

debug95 asks the handler with a packet of its own and waits at most ten seconds or until Ctrl-C.

| test | what it guards |
|---|---|
| `test_answer_writes_the_dump` | An answer on the third look writes DebugSize bytes from dp_Res1 and frees the packet and the port. |
| `test_no_answer_gives_up` | Without an answer debug95 gives up after 50 looks, keeps the packet and port and frees the signal bit. |
| `test_ctrl_c_stops_the_wait` | Ctrl-C on the second look prints ***Break and leaves the packet out like a timeout. |

#### `test_dirty_bits.py`

Dirty-marker I/O ordering per FAT type, and what each failing step must do. No device is opened.

| test | what it guards |
|---|---|
| `test_first_direct_write_marks_both_copies_and_flushes_first` | The first write of a cycle marks both FAT copies dirty and flushes them before the payload goes out; a second write in the same cycle carries the payload alone. |
| `test_flush_restores_clean_only_after_data_barrier` | UpdateDisk restores the clean marks between two barriers and closes the cycle, so clean is published only once the payload is durable. |
| `test_incoming_dirty_card_never_becomes_clean` | A card that arrived dirty stays dirty through a write and a flush; the handler never cleans a state it did not verify. |
| `test_fat12_has_no_marker_io` | FAT12 carries no dirty marker, so a write and a flush produce the payload write alone. |
| `test_fat16_updates_cached_marker_without_other_changes` | The FAT16 marker flips exactly one bit of the cached first sector and the flush puts it back, leaving every other byte alone. |
| `test_fat32_updates_cached_marker_without_other_changes` | The FAT32 marker flips exactly one bit of the cached FAT32 sector and the flush puts it back, leaving every other byte alone. |
| `test_marker_write_failure_blocks_data` | A marker write that fails blocks the payload and latches the write fault, so no metadata reaches a card that does not know it is dirty. |
| `test_marker_barrier_failure_blocks_data` | A barrier that fails after the marker write blocks the payload and leaves both copies dirty, because the marker is not known to be durable. |
| `test_swap_after_initialization_blocks_all_old_card_writes` | A media generation bump between mount and write stops every I/O, so blocks meant for the old card cannot land on the new one. |
| `test_read_only_session_never_writes_marker` | A flush with nothing written issues no I/O at all: a read-only session never marks the card. |
| `test_second_copy_failure_blocks_data_and_latches_fault` | A failure on the second FAT copy blocks the payload and latches the fault, with the first copy already marked. |
| `test_swap_during_marker_read_never_writes_new_card` | A card swap noticed during the marker read aborts before any write, so the new card is left untouched. |
| `test_short_marker_write_blocks_data` | A marker write the device truncates counts as a failure: the payload is blocked and the fault latched. |
| `test_data_barrier_failure_never_restores_clean` | A barrier that fails before the clean marks are rewritten leaves them dirty and writes nothing. |
| `test_clean_copy_failure_returns_failed_flush_without_payload_retry` | A failure while restoring the clean marks reports a failed flush, leaves both copies dirty, latches the fault and blocks the next write instead of retrying the payload. |
| `test_clean_final_barrier_failure_keeps_cycle_pending_and_faulted` | A failing final barrier leaves the cycle pending and the fault latched, so the clean state is not claimed. |
| `test_first_fat_sector_pending_allocation_survives_marker_writes` | A pending allocation in the first FAT sector survives both marker writes and the clean restore, so marking dirty never overwrites FAT content. |
| `test_crash_before_flush_remount_observes_dirty` | A machine lost between the write and the flush leaves the card dirty, and the fresh mount refuses clean eligibility. |
| `test_new_mount_initialization_discards_old_cycle_eligibility` | InitDirtyState discards the eligibility, cycle and in-flight state of the previous medium. |
| `test_failed_mount_probe_cannot_retain_old_clean_eligibility` | A probe whose read failed still mounts, but without clean eligibility and without a latched fault, and it refuses the first write rather than leaving it unmarked. |
| `test_mixed_clean_copies_are_never_promoted_to_clean` | With one FAT copy clean and one dirty the volume is not eligible, and a write and flush leave both copies dirty. |
| `test_fsinfo_publication_failure_never_sets_clean` | An FSInfo write that failed leaves both markers dirty and latches the fault, so a count that never landed is not treated as published. |
| `test_unsupported_update_blocks_managed_payload` | Without the device UPDATE command the marker cannot be made durable, so the managed payload is blocked and the fault latched. |
| `test_device_rejecting_update_blocks_managed_payload` | A device answering IOERR_NOCMD to UPDATE has the capability flag cleared, the payload blocked and the fault latched. |
| `test_fat12_keeps_unsupported_update_behavior` | FAT12 has no marker to flush, so a device without UPDATE still writes the payload and latches no fault. |
| `test_physical_protection_blocks_marker_and_payload` | A physically write-protected medium takes no I/O at all and keeps its clean marks. |
| `test_software_protection_blocks_marker_and_payload` | A soft-locked volume takes no I/O at all and keeps its clean marks. |
| `test_close_after_swap_clears_all_marker_state_without_writes` | Closing after a media swap writes nothing to the new card and clears every marker state field. |
| `test_failed_mount_close_clears_all_marker_state` | Closing a mount that produced no volume writes nothing and clears every marker state field. |
| `test_secondary_probe_failure_allows_mount_but_not_unmarked_writes` | An unreadable second FAT copy still mounts and scans, but the first write is refused rather than written with only one copy marked. |
| `test_recovered_probe_failure_never_earns_clean` | A probe that failed once never earns clean afterwards, even when the following I/O succeeds. |
| `test_probe_allocation_failure_allows_mount_without_clean_eligibility` | An AllocMem failure during the probe still mounts, with no I/O, no fault and no clean eligibility. |
| `test_probe_media_change_is_not_degraded_to_unknown` | A media change during the probe is reported as a change with the fault latched, not degraded to an unknown marker state. |

#### `test_documented.py`

The suite describes itself: every test carries a description and the inventory in INVENTORY.md matches them.

| test | what it guards |
|---|---|
| `test_every_test_method_has_a_description` | Each test method and each test class carries a docstring, so the inventory can state what it guards. |
| `test_inventory_is_current` | The generated block in INVENTORY.md is what list_tests.py produces right now. |

#### `test_example.py`

The smallest complete test in the suite, kept as the worked example.

| test | what it guards |
|---|---|
| `test_ms_date_renders_a_packed_date` | MSDate2Str writes a packed FAT date as DD.MM.YYYY and leaves a1 past it. |

#### `test_exfat_meta_faults.py`

A directory block that fails while an exFAT entry set is rewritten makes the change fail.

| test | what it guards |
|---|---|
| `test_a_readable_directory_takes_the_change` | Without a fault the set is rewritten in place or moved, and the call succeeds. |
| `test_a_fault_in_place_is_reported` | The second block fails while the set is written where it was. |
| `test_a_fault_while_moving_keeps_the_old_set` | The new place fails: the old set stays valid, the lock points at it, the entries taken are free again. |
| `test_a_fault_in_the_last_step_is_reported` | The set is written, then the block fails when the checksum is made. |

#### `test_exfat_upcase.py`

exFAT up-case table: loaded into memory at mount, names hash and compare through it.

| test | what it guards |
|---|---|
| `test_every_unit_folds_through_the_table_in_memory` | After ExLoadUpper every unit maps as the table says, from 512 too, without reading the disk; registers are kept. |
| `test_runs_and_skipped_units_map_as_the_table_says` | Runs of every unit and of every second unit, single units and the units a run skips map exactly as the table says. |
| `test_unmount_frees_what_the_mount_allocated` | ExFreeUpper gives back the block ExLoadUpper allocated, with its size, once. |
| `test_without_memory_the_rules_fold` | When the table does not fit in memory none is kept and the built-in rules fold. |
| `test_an_unreadable_table_is_not_kept` | A read error on the table leaves no table in memory. |
| `test_both_valid_endings_are_taken` | A table may end in an FFFF run up to the last unit or with the literal mapping FFFF of unit FFFF; both are kept and fold. |
| `test_malformed_tables_are_not_used` | An empty, odd, cut, overlong or overshooting table, a wrong TableChecksum or other ASCII mappings leave no table: the built-in rules fold. |
| `test_exfat_names_compare_through_the_table_and_fat_names_through_the_rules` | On exFAT two names are the same exactly when the volume's table folds them alike; FAT keeps the built-in rules. |

#### `test_format.py`

FormatDisk's layout and zero writes: the FAT32 cluster table and the large requests.

| test | what it guards |
|---|---|
| `test_fat32_cluster_sizes` | 4 KiB up to 8 GiB, 8 KiB up to 16, 16 KiB up to 32 and 32 KiB above, at both sides of each step. |
| `test_fat_covers_every_cluster` | The FAT holds an entry for every data cluster plus the two reserved ones, and FAT32 needs 65525 clusters. |

| test | what it guards |
|---|---|
| `test_large_requests` | A FAT's zero blocks go out MaxTransfer at a time from the zero buffer, and every one ends zero. |
| `test_buffer_smaller_than_maxtransfer` | With a buffer smaller than MaxTransfer each request takes the whole buffer. |
| `test_without_buffer` | Without memory for the zero buffer each block is its own request, as before. |
| `test_nothing_to_do` | A count of 0 writes nothing. |
| `test_exfat_without_buffer` | fx_zero without a zero buffer clears the block in a2 first, so each block it writes is zero. |

| test | what it guards |
|---|---|
| `test_floppy_takes_what_it_needs` | A 720K floppy, data from block 14 on, gets a 7 KiB buffer and frees as much. |
| `test_large_volume_takes_128k` | A FAT32 volume with the data far out gets the full 128 KiB. |
| `test_no_limit_takes_128k` | FormatExFat names no limit (-1) and gets the full 128 KiB. |
| `test_without_memory` | Without memory the block count stays 0 and nothing is freed. |

#### `test_helpers.py`

Helper outputs, saved registers and condition codes.

| test | what it guards |
|---|---|
| `test_give_file_info_all_attribute_bytes` | GiveFileInfo maps all 256 MS-DOS attribute bytes to the same AmigaDOS protection bits and returns with a2 and a3 untouched. |
| `test_examine_all_all_attribute_bytes` | ExamineAll skips the volume label for every attribute byte carrying bit 3, emits one record with the same protection bits for all the others, and never writes past the buffer. |
| `test_open_all_leaves_idle_requests_unqueued` | OpenAll leaves the timer and input requests IOF_QUICK and NT_FREEMSG, so a later WaitIO neither waits nor Remove()s an unqueued node the way AROS WaitIO does for NT_REPLYMSG. |
| `test_cache_init_list_sentinels_counters_registers_and_ccr` | CacheInit empties both buffer lists to their sentinel form and zeroes the in-use counters, carrying d0, d1 and a1 through with the other registers and the condition codes untouched. |
| `test_date_to_ms_range` | Date2MS packs a DateStamp as FAT date and time; dates before 1980 become 1 January 1980, after 2107 31 December 2107. |
| `test_ms_date_string_all_packed_dates` | All 65536 dates yield ten DD.MM.YYYY bytes; a1 advances and saved registers survive. |

#### `test_install95.py`

install95 reads its arguments with ReadArgs and writes or reads the language of a fat95 file.

| test | what it guards |
|---|---|
| `test_template` | ReadArgs gets the template with the short switches of the old w and r. |
| `test_write_then_read` | WRITE puts the language into L:fat95 and READ gives its texts back. |
| `test_read_into_the_handler_is_refused` | READ into the handler file itself, under any spelling, fails and leaves it as it was. |
| `test_read_over_another_file` | READ replaces an existing language file that is not the handler file. |
| `test_handler_keyword` | HANDLER names the fat95 file to change, L:fat95 stays as it was. |
| `test_missing_handler_is_named` | A missing handler file is reported by its name. |
| `test_one_mode_required` | Neither or both of WRITE and READ print the usage before any file is touched. |
| `test_handler_size_limit` | A fat95 file up to one byte below 64 KB is read, one of 64 KB is too large. |
| `test_no_memory` | A failed AllocMem is reported and returns 10, so the Installer does not take it for success. |
| `test_bad_arguments_print_the_fault` | A failing ReadArgs prints the DOS fault, returns 10 and frees nothing. |

#### `test_integration.py`

Media generation, cache retention, scan completion and volume locking across the whole handler.

| test | what it guards |
|---|---|
| `test_stale_generation_blocks_io_even_without_change_flag` | A stale media generation blocks I/O on its own, without waiting for the device to report a change. |
| `test_retry_cannot_adopt_new_card_change_number` | A retry after a write failure keeps the original change number, so it cannot resume onto a card that was swapped in meanwhile. |
| `test_short_write_is_failure` | A device that transfers fewer bytes than asked is a write failure and latches the fault. |
| `test_fat_failure_retains_window` | A FAT write that failed keeps the window and its pending flag, so the change is retried instead of lost. |
| `test_one_dirty_copy_disables_fast_mount` | One dirty FAT copy is enough to refuse clean eligibility, and the probe that finds it only reads. |
| `test_close_after_swap_never_flushes_old_buffers` | Closing after a media swap writes no buffer of the old card and drops the FAT window. |
| `test_failed_single_buffer_eviction_keeps_original_slot` | A one-entry cache eviction that failed keeps the original block and its dirty flag, and does not read the replacement over it. |
| `test_failed_fat_eviction_keeps_original_window` | A FAT window eviction that failed keeps the original window position and its pending flag. |
| `test_failed_fat_read_never_invents_writable_entries` | A FAT read that failed leaves the window marked invalid instead of presenting invented entries as usable. |
| `test_update_disk_reports_flush_failure` | UpdateDisk reports a failed barrier to the caller and latches the write fault. |
| `test_failed_mount_close_discards_cache_without_volume_node` | A close with no volume node writes nothing and drops both the one-entry cache and the FAT window. |
| `test_no_media_close_discards_remaining_cache` | A close with no medium present writes nothing and drops both the one-entry cache and the FAT window. |
| `test_failed_update_stops_motor_on_same_medium` | A failed update on the same medium still stops the motor and clears the idle work flags. |
| `test_failed_update_does_not_stop_replacement_motor` | A failed update after a swap leaves the replacement medium's motor alone. |
| `test_unlock_does_not_hide_latched_write_fault` | Unlocking clears the soft lock but leaves the latched write fault and the write-protected state visible. |
| `test_failed_flush_clears_idle_work_without_clearing_dirty_buffers` | A flush that failed clears the idle work flags but keeps the buffers flagged dirty, so their content is not dropped. |
| `test_manual_diskchange_flushes_same_medium` | A manual disk change on the same medium flushes the pending buffer and leaves the card marked clean. |
| `test_failed_eviction_does_not_reclassify_file_buffer` | An eviction that failed leaves the buffer's kind, the per-kind counters and its place on the list as they were. |
| `test_fat_reserved_entry_unchanged_through_metadata_and_close` | The reserved FAT entry is byte-identical after a metadata write and a close, across all four FAT-copy writes. |
| `test_fat_write_preserves_reserved_entry_in_each_copy` | A FAT write carries the changed entry into both copies and leaves the reserved entry untouched in each. |
| `test_swap_during_marker_read_blocks_metadata` | A swap noticed during the marker read stops after that read and leaves the buffer dirty. |
| `test_foreign_single_eviction_failure_retains_both_buffers` | When evicting a foreign one-entry block fails, that block and the pending multi-block buffer both keep their content and dirty flags, and no payload is written. |
| `test_open_resets_prior_medium_state_on_failed_probe` | A failed probe on open resets every per-medium state field and records the new mount generation, without touching the device. |
| `test_scan_read_failure_does_not_publish_partial_count` | A scan stopped by a read failure does not complete, and the partial count it reached is never published. |
| `test_scan_directory_buffer_failure_does_not_complete` | A scan that cannot obtain a directory buffer does not complete and records no read failure. |
| `test_scan_allocation_failure_does_not_complete` | A scan that cannot allocate does not complete and issues no I/O. |
| `test_interrupted_scan_does_not_complete` | A scan the user aborts does not complete, so its count is not treated as known. |
| `test_update_publishes_count_after_metadata_barrier` | UpdateDisk marks, writes the metadata, publishes the real count behind a barrier and ends with a final flush. |
| `test_successful_scan_publishes_count_without_touching_reserved_entry` | A completed scan publishes its count and leaves the reserved FAT entry of both copies untouched. |
| `test_new_check_recovers_prior_plain_read_failure` | A new scan clears the read-failure count an earlier one left and publishes its result without a write fault. |
| `test_prior_plain_read_failure_does_not_block_known_count` | An earlier plain read failure does not stop a count the handler actually knows from being published. |
| `test_diskstatus_keeps_faulted_volume_write_protected` | DiskStatus on a faulted volume issues only the change-state and protection queries and keeps reporting write-protected although the medium itself is writable. |
| `test_softlock_flushes_accepted_metadata_before_locking` | A soft lock that is accepted flushes the pending metadata behind a barrier and stores the key, leaving the following close with nothing to write. |
| `test_softlock_failed_flush_retains_accepted_metadata` | A soft lock whose flush failed is not applied: the fault latches, the buffer stays dirty and the payload is not written. |
| `test_diskstatus_refreshes_physical_writability` | DiskStatus re-reads the device protection and promotes the volume back to writable when the medium is. |
| `test_promoted_volume_flushes_accepted_fat_change` | A volume promoted back to writable accepts a FAT change and flushes it to both copies with no fault. |
| `test_diskstatus_records_physical_protection_only` | DiskStatus records physical protection in the device flags and reports the volume write-protected. |
| `test_softlock_does_not_clear_physical_writability` | A soft lock leaves the physical writability flag set, so lifting the lock needs no fresh probe. |
| `test_unreported_transfer_length_fails_closed` | A driver reporting no error but no transferred length is treated as a failure: the fault latches, the volume goes write-protected, nothing is written and the buffer stays dirty. |
| `test_idle_flush_publishes_once_per_batch` | The idle flush publishes the count once per batch of metadata rather than once per block, and an idle flush with nothing pending issues no I/O at all. |
| `test_idle_flush_publishes_completed_scan_count` | The idle flush publishes the count a completed scan produced and clears the pending flag. |

#### `test_mutation_faults.py`

Failed FAT access stops mutation and reports failure to file operations.

| test | what it guards |
|---|---|
| `test_free_chain_stops_before_failed_entry` | An unreadable first link frees nothing and returns false. |
| `test_failed_free_keeps_an_unset_allocation_hint` | A first-link failure preserves NextFreeCluster=0 instead of publishing -1. |
| `test_free_chain_counts_only_the_successfully_freed_prefix` | A later read error retains prefix accounting without claiming rollback. |
| `test_delete_keeps_object_metadata_after_failed_free` | FreeObj fails without clearing the file size, first cluster or append hint. |
| `test_zero_truncate_preserves_metadata_on_read_error` | Truncate-to-zero keeps metadata when the first FAT lookup fails. |
| `test_nothing_is_freed_while_the_entry_still_uses_it` | Resize and delete fail and free nothing when the directory entry can not be written. |
| `test_partial_truncate_does_not_cut_at_a_failed_lookup` | Boundary lookup failure writes no false EOC and reports the read error. |
| `test_growth_does_not_report_old_size_as_success_on_read_error` | Growth reports failure, rather than partial disk-full success, on read error. |
| `test_disk_full_growth_still_returns_the_partially_allocated_size` | Disk full after one new cluster retains the established partial-resize result. |
| `test_missing_fat_does_not_turn_stale_disk_full_into_partial_resize` | Missing FAT during growth returns failure even after an earlier disk-full error. |
| `test_allocation_rejects_media_change_before_marking_new_cluster` | A generation change after lookup prevents marking and restores the free count. |
| `test_failed_predecessor_write_reports_failure_after_allocating_cluster` | A failed predecessor-window reload reports failure; the allocated cluster stays counted. |
| `test_entry_write_failure_latches_and_replaces_stale_disk_full` | A refused mutation invalidates scan success and replaces stale disk-full status. |
| `test_failed_exfat_gap_fill_restores_the_handle_without_io` | A failed zero fill in front of an exFAT write puts handle, append pointer and valid data length back and keeps the write error. |

#### `test_name_escapes.py`

Long names: characters outside the code page as escapes such as ^880 (written here with %, as Control n% sets it), ^^ for a ^ that would read as one; Control -n shows them as _.

| test | what it guards |
|---|---|
| `test_escape_matches_the_reference_form` | ExPutEscape writes the same characters as the reference encoder for 0x80 and above, in all three lengths. |
| `test_escape_stops_at_the_end_of_the_name` | ExPutEscape writes nothing and returns 0 when the escape does not fit the 104 bytes of name. |
| `test_parse_is_the_inverse_and_rejects_what_the_rules_reject` | ExParseEscape returns the code point and moves past the escape, or returns -1 and leaves a1 alone, exactly like the reference decoder on valid, odd-cased, overlong, truncated and random digit strings. |
| `test_count_units` | ExCountUnits counts a valid escape as one unit, an escape above 0xFFFF as two, %% as one and a stray % as itself. |
| `test_units_to_name_without_a_code_page` | ExAddUnit keeps Latin-1 characters, escapes the rest, joins surrogate pairs into one escape and hides names it cannot show. |
| `test_name_longer_than_the_limit_is_hidden` | ExAddUnit accepts 104 bytes of name and fails on the 105th, escapes included. |
| `test_units_to_name_with_a_code_page` | With a code page ExAddUnit maps through the inverse table and escapes a character that is missing, also when its page exists and the slot holds the filler '_'. |
| `test_name_to_units_with_a_code_page` | ExNextUnit turns code page characters above 0x7F into their Unicode value without the bit that 2*index leaves in the low byte, and decodes escapes including a surrogate pair. |
| `test_percent_shows_as_two_where_it_would_read_as_an_escape` | ExAddUnit writes a % as %% only when the text behind it starts with % or reads as an escape, so U+0025 U+0038 U+0038 U+0030 and U+0100 show differently. |
| `test_shown_names_read_back_as_their_units` | For random names with % runs, digits and characters outside the code page, ExAddUnit writes the reference text, ExNextUnit and ExCountUnits read it back as the same units, with and without a code page. |
| `test_typed_names_mean_what_the_reference_decodes` | Typed text with %, %% and escapes: ExNextUnit and ExCountUnits agree with the reference decoder, and the units shown again give the canonical text. |
| `test_percent_doubling_needs_room` | A % that becomes %% needs one more byte of the 104: a name that fits only with a single % is hidden. |
| `test_short_name_shows_its_percent_like_a_long_name` | ExShowPct doubles the % of an 8.3 name where the reference encoder does, in place, and leaves a0 behind the 0. |
| `test_short_name_listing_doubles_its_percent` | GetBName shows an 8.3 name with its spaces trimmed and its % doubled where the reference encoder does, with the length byte to match, in at most 21 characters. |
| `test_created_name_is_stored_as_listed` | ExShowName stores a typed name (up to 0 or /) as the text a listing shows for its units, with its length, so %%, lower-case escape digits and escapes of code page characters take their listed form; registers kept. |
| `test_short_name_from_a_typed_percent` | MakeShortName takes %% as one % and an escape as a character outside 8.3, so %%880.txt and %880.txt get different short names. |
| `test_parse_limits_of_every_form` | ExParseEscape agrees with the reference decoder at every limit: smallest and largest code point of each form, the form below and above, surrogate and noncharacter edges, 0x10FFFF and 0x110000, in all forms that can hold the value, upper and lower case. |
| `test_parse_rejects_the_characters_next_to_the_digit_ranges` | ExParseEscape does not read ':' '@' '[' '`' '{' and other neighbours of 0-9, A-V, a-v as digits, in any position. |
| `test_add_unit_surrogate_and_range_edges` | ExAddUnit at the edges of the surrogate ranges: first and last pair, 0xD800 pending, 0xDC00 alone, a second unit just below/above the low range, 0xD7FF and 0xE000 as characters, 0xFFFD ok and 0xFFFF hidden. |
| `test_add_unit_pair_to_escape_values` | Every pair edge gives the escape of the right code point (low, high and middle values of the 10+10 bit split). |
| `test_add_unit_hides_an_ascii_character_missing_from_the_code_page` | With a code page that lacks an ASCII character, ExAddUnit hides the name instead of writing an escape for a value below 0x80. |
| `test_add_unit_code_page_filler_and_page_lookup` | With a code page, a character whose page exists but whose slot holds the filler, or whose page does not exist, is escaped, also if its low byte looks like '_' or like a high byte that has a page. |
| `test_upper_unit` | UpperUnit maps the lower case letters of Latin, Greek, Cyrillic, Armenian and full-width ASCII to their Unicode upper case and never maps a unit anywhere else. |
| `test_same_rest_is_a_case_blind_compare` | ExSameRest finds two names equal exactly when their code units are equal after UpperUnit, whether the difference lies inside an escape, in a %% where the disk name shows %, in a byte from 0x80 or behind an escape, with or without a code page. |
| `test_same_rest_keeps_the_wanted_units_for_the_next_entry` | ExSameRest converts the wanted name once and compares it with every following disk name like a fresh conversion would. |
| `test_escape_routines_keep_the_registers_the_callers_use` | ExPutEscape and ExAddUnit (also with a % waiting) leave d1-d6 and a0, a2-a6 alone (rxms_conv keeps its counters in d3/d5), ExParseEscape leaves d1-d7 and a0, a2-a6 (ExNextUnit keeps the pending surrogate in d4), on success and on failure; UpperUnit and ExSameRest change only their result. |

| test | what it guards |
|---|---|
| `test_control_sets_the_escape_character` | n or +n takes the next character when it is one of % ! $ @ ^ `, keeps the old one otherwise; -n takes none and turns escapes off; other options around it still apply. |
| `test_control_e_switches_exfat` | +e turns exFAT on, -e turns it off, and neither touches the escape character. |

| test | what it guards |
|---|---|
| `test_units_outside_the_code_page_show_as_underscore` | ExAddUnit puts _ for a character outside Latin-1 and for a surrogate pair, keeps Latin-1, and still hides what it cannot show. |
| `test_typed_escapes_are_plain_characters` | ExNextUnit and ExCountUnits read ^880, %880 and ^^ character by character. |

#### `test_name_filter.py`

The name search leaves out other long names before it converts them.

| test | what it guards |
|---|---|
| `test_the_wanted_name_passes_in_any_case` | Every length up to the limit passes, in either case, also with characters from $80 and a %. |
| `test_other_names_are_left_out` | A name of another length or with another ASCII character is rejected, wherever it differs. |
| `test_characters_beyond_ascii` | Characters from $80 fold as in the full comparison and differ from ASCII ones. |
| `test_a_code_page_gives_the_units` | With a code page loaded a typed byte stands for its character there, in either case. |
| `test_letters_and_their_neighbours` | Only letters fold: @ and `, [ and { stay different. |

#### `test_parse_debug95.py`

tools/parse_debug95.py reads debug95 dumps with the layout of src/fat95_vars.i.

| test | what it guards |
|---|---|
| `test_layout_is_clean` | src/fat95_vars.i and the field accesses of src/fat95.s pass the check that make runs before it assembles the handler. |
| `test_offsets_match_the_assembler` | Each field offset and VarsSizeof the parser reads equals the value vasm assembles from the same file. |
| `test_check_finds_an_overlap` | A field whose .l size runs into the next field fails the check. |
| `test_check_finds_a_field_out_of_order` | An offset below the one of the field above fails the check. |
| `test_check_finds_a_wide_access` | A longword access to a word field fails the check unless the field comment lists .l too. |
| `test_check_finds_a_bad_summary_line` | A summary line with an unknown format or field fails the check. |

| test | what it guards |
|---|---|
| `test_summary_decodes_a_dump` | Type, name, sizes, flags and error codes of a dump show as text. |
| `test_other_build_is_named` | A dump whose size differs from the layout warns that it needs the layout of its own build. |

#### `test_resize.py`

File handles follow the replacement chain after truncate-to-zero and growth.

| test | what it guards |
|---|---|
| `test_truncate_at_eof_then_extend_retargets_handles` | Truncation writes the entry, frees the chain and resets both handles; growth points both at the new chain. |

#### `test_selector.py`

Partition selection from DosType bytes and device-name suffixes.

| test | what it guards |
|---|---|
| `test_device_name_uses_only_the_trailing_number` | Name selectors cover 0..254; absent digits select the first partition. |
| `test_registration_suffix_does_not_select_a_partition` | A trailing dot-number suffix is ignored when resolving the partition. |
| `test_out_of_range_names_fail_without_replacing_the_selector` | Values above 254, including overflowing digit runs, reject the mount. |
| `test_dos_type_byte_ignores_the_device_name` | Non-marker DosTypes select their low byte regardless of the device name. |

| test | what it guards |
|---|---|
| `test_selector_is_index_plus_one` | CF<n> and FAT\<n+1> both reach pe_PartIndex n. |
| `test_selector_zero_takes_the_lowest_index` | FAT\0 on partitioned media falls back to the lowest FAT index. |
| `test_absent_and_other_unit_entries_are_skipped` | A removed card's entry or another unit's never answers the index. |

| test | what it guards |
|---|---|
| `test_first_block_follows_the_block_size` | 512 to 4096 divides, 4096 to 512 multiplies, both exactly. |
| `test_unaligned_or_too_large_start_is_refused` | A start that is no whole number of new blocks, or that overflows, is kept and refused. |
| `test_unregister_passes_the_registered_start` | After the switch, UnregisterPartition still names the row's start. |

| test | what it guards |
|---|---|
| `test_fat_type_names` | FATType 0/1/-1/-2 name FAT12/FAT16/FAT32/exFAT, an undecided 2 none. |
| `test_registered_row_gets_the_name` | SetPartitionFs gets the registered start, the name and the node. |
| `test_older_library_is_not_called` | A ptable.library without the LVO is left alone. |

| test | what it guards |
|---|---|
| `test_new_entry_holds_this_code` | Without an entry for the DosType RegisterFS adds one with this version and code. |
| `test_older_entry_points_at_this_code` | An entry of an older fat95 gets this code, version, flags and name, the old segment stays loaded. |
| `test_same_or_newer_entry_keeps_its_code` | An entry of the same version or a newer one keeps its segment, version and name. |

| test | what it guards |
|---|---|
| `test_init_registers_fat_and_exf_with_the_device_schemes` | FAT\0..FAT\12 cover partition indexes 0..11, then 0x464154FF; EXF\0..EXF\12 and 0x455846FF follow. |

#### `test_serialize.py`

SerializeDisk must propagate the result of flushing its changes.

| test | what it guards |
|---|---|
| `test_failed_flush_reports_failure` | A failed flush returns failure and preserves the device error. |
| `test_successful_flush_reports_success` | A successful flush still returns success. |

#### `test_short_names.py`

8.3 names: Amiga characters from $A0 through the [oem] table, 64 entries as before or 96 with $E0..$FF.

| test | what it guards |
|---|---|
| `test_64_entries_fold_the_upper_range` | With 64 entries $E0..$FF take the entry $20 below, as before the table grew. |
| `test_96_entries_map_the_upper_range` | With 96 entries $E0..$FF have their own entries: $FF no longer lands on the entry of $DF. |
| `test_no_table_keeps_the_char` | Without a table a char from $A0 stays, $E0..$FF in upper case. |
| `test_char2ms` | Char2MS maps through the table, and without one gives the upper case Amiga char instead of the char minus $A0. |
| `test_inverse_takes_the_lowest_char` | StrPc2Amiga turns an OEM byte back into the lowest Amiga char that maps to it, the upper case one. |

### Scripts

Not collected by `unittest`; each one is run on its own.

`gated` runs under `make test` and must exit 0. `handler-in-the-loop tier` is the tier `make test-amifuse` drives: `amifuse_suite.py`, `amifuse_media.py --suite` and `amifuse_format.py` run there; other image scripts run by hand. `library` entries are imported by the others, never run.

| file | status | what it checks |
|---|---|---|
| `amifuse_bench.py` | handler-in-the-loop tier | CPU cycles and device requests per file operation, the built handler against a baseline release, on emulated 68000 and 68020. |
| `amifuse_bridge.py` | library for the handler-in-the-loop tier | Raw-FAT adapter between AmiFUSE's HandlerBridge and the fat95 handler, with the observer that records what reaches the device. Patches nothing on disk; the changes are made to the imported objects at runtime. |
| `amifuse_dosrules.py` | handler-in-the-loop tier | What DOS packets answer for names longer than 104 characters, paths through a file, shared opens and record locks. Two file handles on one file, each write, read, seek and resize checked against a model, also when one handle grows the file behind the other. fsck.fat or fsck.exfat checks the volume afterwards, on FAT12, FAT16, FAT32 and exFAT. |
| `amifuse_exfat.py` | handler-in-the-loop tier | exFAT images mounted by the built handler: volume name, directory listings, sizes and file contents are compared with the Python oracle in exfat_image.py. |
| `amifuse_fat_names.py` | handler-in-the-loop tier | FAT long names with characters outside the code page: the built handler shows them as escapes (written here with %, run with Control n% and with the default ^ swapped in, and _ under Control -n) and lists, opens, edits, creates, renames and deletes the right file or directory on FAT12, FAT16 and FAT32; a Python parser and fsck.fat read the result back. |
| `amifuse_faults.py` | handler-in-the-loop tier | Device errors, damaged volumes and sizes near 4 GBytes: after each of them no data go to the wrong place, no cluster gets lost or counted twice, and a failure is reported, on FAT12, FAT16, FAT32 and exFAT. |
| `amifuse_format.py` | handler-in-the-loop tier | ACTION_FORMAT on FAT12, FAT16 and FAT32 images: fsck.fat accepts the result and the boot sectors carry the boot code stub. |
| `amifuse_full_dir.py` | handler-in-the-loop tier | A new object in a directory whose last slot holds a locked entry: open for writing, open for update, CreateDir and Rename create it on FAT12, FAT16 and FAT32 and leave the last entry alone, also when a free slot moves that entry, when the new group starts a new cluster and in a full FAT12/16 root; renaming that last entry keeps its data. fsck.fat and a Python parser read the result back. |
| `amifuse_fuse.py` | handler-in-the-loop tier | Real FUSE mount, write, unmount and remount of the built handler, one run per image profile. |
| `amifuse_images.py` | library for the handler-in-the-loop tier | Reproducible FAT fixtures and the independent oracle that checks them: a pure-Python FAT parser plus fsck.fat and mtools. Images are unpartitioned regular files; never pass a device path. |
| `amifuse_io_ab.py` | handler-in-the-loop tier | A/B device-request counts between two handler binaries. Counts requests, not Amiga wall-clock time. |
| `amifuse_media.py` | handler-in-the-loop tier | Media removal and replacement under a running handler: the handler process is kept alive while the card is pulled, swapped or made to fail. |
| `amifuse_metadata.py` | handler-in-the-loop tier | Protection bits, comments, owners, dates, moves and locks through DOS packets, checked against a model of the tree, on FAT12, FAT16, FAT32 and exFAT. |
| `amifuse_seek.py` | handler-in-the-loop tier | Seeks in fragmented files of thousands of clusters: every read after a random seek is checked against a model, while the files grow, shrink and get replaced through other handles, on FAT12, FAT16, FAT32 and exFAT. fsck.fat or fsck.exfat checks the volume afterwards. |
| `amifuse_short_write.py` | handler-in-the-loop tier | A write that runs into disk full writes what fits; after a delete frees space the same handle writes on, and the file holds both parts in order on FAT12, FAT16 and FAT32. fsck.fat and mtools read the result back. |
| `amifuse_suite.py` | handler-in-the-loop tier | Packet-level matrix: the built 68020 handler is driven with real DOS packets against real FAT12, FAT16 and FAT32 images, and every result is read back in Python. Each case runs in a timed child process. |
| `amifuse_summary.py` | CI helper for the handler-in-the-loop tier | Turn the output of make test-amifuse into a markdown summary: what each suite checks, what each case and scenario means, and its result. |
| `audit_extenddir_check.py` | gated | Regression check: the '..' entry of a new directory names its parent, so the parent cluster survives MakeIntRef. |
| `audit_ptable_check.py` | gated | Regression check: the ptable wrappers act on d0, not on the condition codes exec.library's OpenLibrary happens to leave on the ROM-bootstrap retry. Each routine is driven with both flag polarities for both outcomes; the result must depend only on the returned base. |
| `exfat_image.py` | library for the handler-in-the-loop tier | exFAT fixtures and the independent oracle: images start from mkfs.exfat, a pure-Python writer adds files and directories (contiguous, fragmented, long names, sparse files above 4 GiB), and a pure-Python reader lists and verifies the result. Images are unpartitioned regular files; never pass a device path. |
| `harness.py` | library | Run assembled handler routines with mocked device and Exec calls. |
| `lsfsres_paging.py` | gated | lsfsres lists FileSystem.resource, so it walks the list under Forbid and prints from a copy; the pause between screenfuls must not reach the shell with the console left in RAW mode, and must not happen at all when either stream is redirected. Real assembled code from src/lsfsres.s, mocked dos.library and exec. |

### Integration scenarios

Run by `make test-integration` from `integration/scenarios.yaml`; [integration/README.md](integration/README.md) describes the suite.

| scenario | status | OS | what it checks |
|---|---|---|---|
| `floppy_fat12` | integration | 3.2.3-a1200, 3.1-a1200, 3.2.3-a600, 3.1-a600 | PC 720K floppy, FAT12, through mfm.device |
| `floppy_nodisk` | integration | 3.2.3-a1200, 3.1-a1200, 3.2.3-a600, 3.1-a600 | PC 720K floppy taken out before the inhibit, as sagasd.device does with a card |
| `disk_fat16` | integration | all | disk, MBR, FAT16 partition |
| `disk_fat32` | integration | all | disk, MBR, FAT32 partition |
| `disk_exfat` | integration | all | disk, MBR, exFAT partition |
| `disk_exfat_512k` | integration | all | disk, MBR, exFAT partition with clusters of 512 KBytes |
| `files_fat32` | integration | all | FAT32: files and directories copied, moved, protected, dated and deleted with the AmigaDOS commands |
| `files_exfat` | integration | all | exFAT: files and directories copied, moved, protected, dated and deleted with the AmigaDOS commands |
| `sf_fat32` | integration | all | disk without a partition table, FAT32 from block 0 |
| `sf_exfat` | integration | all | disk without a partition table, exFAT from block 0 |
| `sf_exfat_big` | integration | 3.2.3-a1200, 3.2.3-a600, aros, apolloos | disk without a partition table, exFAT: a file just past 4 GiB written with dd and copied |
| `names` | integration | all | long names outside the code page as ^ escapes: listed, typed, copied, renamed, deleted and created |
| `install95` | integration | all | install95 writes and reads back every language, reports its errors, and a czech handler lists and creates czech names |
| `names_pct` | integration | all | Control +n%: long names outside the code page as % escapes, ^ a plain character |
| `names_off` | integration | all | Control -n: characters outside the code page as _, ^ a plain character |
| `installer` | integration | 3.2.3-a1200, 3.2.3-a600 | the Installer scripts of the archive in NOVICE: Language keeps another fat95 version, Install puts this one in place |
| `rdb_fat32` | integration | all | disk with an RDB that carries fat95 and a FAT32 partition, mounted by the OS |
| `rdb_exfat` | integration | all | disk with an RDB that carries fat95 and an exFAT partition, mounted by the OS |
| `stress_fat12` | integration | 3.2.3-a1200, 3.1-a1200, 3.2.3-a600, 3.1-a600 | FileSystemStressTest on a PC 720K floppy, FAT12: two writers, large files, volume filled |
| `stress_fat16` | integration | all | FileSystemStressTest on an MBR FAT16 partition: two writers, large files, volume filled |
| `stress_fat32` | integration | all | FileSystemStressTest on an MBR FAT32 partition, 512-byte clusters: two writers, large files, volume filled |
| `stress_exfat` | integration | all | FileSystemStressTest on an MBR exFAT partition: two writers, large files, volume filled |

<!-- TESTS:END -->
