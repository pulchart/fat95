# Makefile for fat95 filesystem handler
#
# Usage: make [options] [target]
#   help - show detailed usage output

# Release version: YYYYMMDD package date + optional in-progress suffix
# (-dev, -rc1, ...). Empty suffix for a final release.
RELEASE_DATE = 20261229
VERSION_SUFFIX =

# fat95 filesystem handler version
FAT95_MAJOR = 5
FAT95_MINOR = 3
FAT95_VERSION_SUFFIX =
FAT95_DATE = 29.12.2026

# Tools versions
INSTALL95_MAJOR = 4
INSTALL95_MINOR = 0
INSTALL95_VERSION_SUFFIX =
INSTALL95_DATE = 27.11.2026

DD_MAJOR = 2
DD_MINOR = 7
DD_VERSION_SUFFIX =
DD_DATE = 03.10.2026

DEBUG95_MAJOR = 3
DEBUG95_MINOR = 20
DEBUG95_VERSION_SUFFIX =
DEBUG95_DATE = 27.11.2026

SETFILESIZE_MAJOR = 1
SETFILESIZE_MINOR = 1
SETFILESIZE_VERSION_SUFFIX =
SETFILESIZE_DATE = 25.01.2026

BOOT95_MAJOR = 3
BOOT95_MINOR = 19
BOOT95_VERSION_SUFFIX =
BOOT95_DATE = 25.01.2026

LSFSRES_MAJOR = 1
LSFSRES_MINOR = 3
LSFSRES_VERSION_SUFFIX =
LSFSRES_DATE = 03.10.2026

# CI sets CI_SUFFIX (-pr<n>.<hash>, ...); it replaces every suffix above,
# so no CI build carries the name of a release
CI_SUFFIX ?=

# Derived versions
VERSION = $(RELEASE_DATE)$(or $(CI_SUFFIX),$(VERSION_SUFFIX))
# Human-readable date derived from RELEASE_DATE (YYYYMMDD -> DD.MM.YYYY)
DATE = $(shell echo "$(RELEASE_DATE)" | sed 's/\([0-9]\{4\}\)\([0-9]\{2\}\)\([0-9]\{2\}\)/\3.\2.\1/')

FAT95_VERSION       = $(FAT95_MAJOR).$(FAT95_MINOR)$(or $(CI_SUFFIX),$(FAT95_VERSION_SUFFIX))
INSTALL95_VERSION   = $(INSTALL95_MAJOR).$(INSTALL95_MINOR)$(or $(CI_SUFFIX),$(INSTALL95_VERSION_SUFFIX))
DD_VERSION          = $(DD_MAJOR).$(DD_MINOR)$(or $(CI_SUFFIX),$(DD_VERSION_SUFFIX))
DEBUG95_VERSION     = $(DEBUG95_MAJOR).$(DEBUG95_MINOR)$(or $(CI_SUFFIX),$(DEBUG95_VERSION_SUFFIX))
SETFILESIZE_VERSION = $(SETFILESIZE_MAJOR).$(SETFILESIZE_MINOR)$(or $(CI_SUFFIX),$(SETFILESIZE_VERSION_SUFFIX))
BOOT95_VERSION      = $(BOOT95_MAJOR).$(BOOT95_MINOR)$(or $(CI_SUFFIX),$(BOOT95_VERSION_SUFFIX))
LSFSRES_VERSION     = $(LSFSRES_MAJOR).$(LSFSRES_MINOR)$(or $(CI_SUFFIX),$(LSFSRES_VERSION_SUFFIX))

# Installer scripts: the package version and the fat95 that install95 fits
INSTALL_SED = -e "s|@VERSION@|$(VERSION)|g" -e "s|@DATE@|$(DATE)|g" \
	-e "s|@FAT95_MAJOR@|$(FAT95_MAJOR)|g" -e "s|@FAT95_MINOR@|$(FAT95_MINOR)|g" \
	-e "s|@FAT95_VERSION@|$(FAT95_VERSION)|g"

# ptable.library + lsptres versions/dates read from the ptable build stamps.
PLIB_VERSION    = $(firstword $(shell cat $(PTABLE_VERSION_FILE) 2>/dev/null))
PLIB_DATE       = $(word 2,$(shell cat $(PTABLE_VERSION_FILE) 2>/dev/null))
LSPTRES_VERSION = $(firstword $(shell cat $(PTABLE_LSPTRES_VERSION_FILE) 2>/dev/null))
LSPTRES_DATE    = $(word 2,$(shell cat $(PTABLE_LSPTRES_VERSION_FILE) 2>/dev/null))

# Component table driving TOOLS and the README/dist auto-gen blocks.
COMPONENTS = FAT95 INSTALL95 DD DEBUG95 SETFILESIZE BOOT95 LSFSRES PLIB LSPTRES

FAT95_NAME         = fat95
FAT95_KIND         = handler
INSTALL95_NAME     = install95
INSTALL95_KIND     = tool
INSTALL95_TARGET   = $(TARGET_INSTALL95)
DD_NAME            = dd
DD_KIND            = tool
DD_TARGET          = $(TARGET_DD)
DEBUG95_NAME       = debug95
DEBUG95_KIND       = tool
DEBUG95_TARGET     = $(TARGET_DEBUG95)
SETFILESIZE_NAME   = SetFileSize
SETFILESIZE_KIND   = tool
SETFILESIZE_TARGET = $(TARGET_SETFILESIZE)
BOOT95_NAME        = boot95
BOOT95_KIND        = tool
BOOT95_TARGET      = $(TARGET_BOOT95)
LSFSRES_NAME       = lsfsres
LSFSRES_KIND       = tool
LSFSRES_TARGET     = $(TARGET_LSFSRES)
# Bundled from the ptable repo.
PLIB_NAME          = ptable.library
PLIB_KIND          = library
LSPTRES_NAME       = lsptres
LSPTRES_KIND       = tool
LSPTRES_TARGET     = dist/c/lsptres

# CPU tiers for the handler fan-out (tools stay single-tier).
CPUS = 68080 68020 68000

# ptable.library variants bundled under libs/<flavor>/<cpu>/.
PLIB_FLAVORS = small/68020 small/68000 full/68020 full/68000

# Archive drawer per artifact kind; the handler lives in l/, the library in libs/.
_drawer_handler = l
_drawer_library = libs

# Per-component "name:target:version:date" entries; handler fans out over $(CPUS).
# A fanned-out artifact is named by its archive-relative path, so two tiers of the
# same file never share a line in the readme CHECKSUMS block.
define _artifact_entries
$(if $(filter tool,$($(1)_KIND)),\
$($(1)_NAME):$($(1)_TARGET):$($(1)_VERSION):$($(1)_DATE),\
$(foreach c,$(if $(filter library,$($(1)_KIND)),$(PLIB_FLAVORS),$(CPUS)),$(_drawer_$($(1)_KIND))/$(c)/$($(1)_NAME):$(DISTDIR)/$(_drawer_$($(1)_KIND))/$(c)/$($(1)_NAME):$($(1)_VERSION):$($(1)_DATE)))
endef

# "PREFIX|name|version|date" per component, fed to tools/components.sh
# (the README.md block and the .readme list both render from this).
COMPONENT_ARGS = $(foreach c,$(COMPONENTS),'$(c)|$($(c)_NAME)|$($(c)_VERSION)|$($(c)_DATE)')

# Component summary with literal `\n` for GNU sed substitution; plain
# text (no markdown), changed-since-previous-tag components flagged "(new)".
COMPONENT_VERSIONS_NL = $(shell CI_SUFFIX='$(CI_SUFFIX)' sh tools/components.sh plain $(COMPONENT_ARGS))

# Generate version include files for assembler
VERSION_FAT95_INC = src/fat95_version.i
VERSION_INSTALL95_INC = src/install95_version.i
VERSION_DD_INC = src/dd_version.i
VERSION_DEBUG95_INC = src/debug95_version.i
VERSION_SETFILESIZE_INC = src/setfilesize_version.i
VERSION_BOOT95_INC = src/boot95_version.i
VERSION_LSFSRES_INC = src/lsfsres_version.i

# Verbose mode (V=1 for verbose output)
ifeq ($(V),1)
  Q =
  DEFINITIONS =
else
  Q = @
  DEFINITIONS = -quiet
endif

ifeq ($(V),1)
  TESTFLAGS = -v
  TESTQUIET =
else
  TESTFLAGS = -q
  TESTQUIET = >/dev/null
endif

# Every target runs in the amiga-toolchain image: the tools are on its PATH,
# VBCC and NDK in its environment
TOOLCHAIN_IMAGE ?= ghcr.io/pulchart/amiga-toolchain:latest
#TOOLCHAIN_IMAGE ?= docker.io/pulchart/amiga-toolchain:latest

TESTDIR = tests
TEST_CPUS = 68000 68020
AMIFUSE_CYCLES ?= 100

# Flags
# VASMFLAGS is the base set shared by both CPU tiers; per-tier CPU flag
# (-m68020 -D__68020__=1 / -m68000) is appended in the individual build
# rules below.  Tools are always built 68000 (single tier).
VASMFLAGS = -Fhunkexe -nosym $(DEFINITIONS)

# The 68000 tier outgrows 32 Kbyte, so a few bsr become jsr (warning 2047).
VASMFLAGS += -nowarn=2047

# The handler is also loaded from an RDB by the Kickstart, whose loader knows
# HUNK_RELOC32 but not HUNK_RELOC32SHORT. -opt-allbra shortens sized branches too.
HANDLERFLAGS = -kick1hunks -opt-allbra

# LockRecord() and UnLockRecord(). RECORDLOCKING=0 leaves them out.
RECORDLOCKING ?= 1
ifeq ($(RECORDLOCKING),1)
HANDLERFLAGS += -DRECORDLOCKING=1
endif

# CPU tier flags
# -D__68020__=1 enables the 020+ inline math paths (mulu.l / divul.l /
# bfffo) inside src/fat95.s via the UMUL32 / UDIVMOD32 / LOG2 macros.
# Must not be set for the 68000 tier or tools.
# -D__68080__=1 adds the Apollo 68080 paths on top of the 020+ ones,
# so the 080 tier sets both.
VASMCPU_080 = -m68020 -D__68080__=1 -D__68020__=1
# APOLLOON=1 adds the LineA opcodes (clr.q, movs.b) and the SR write that
# enables them. Off by default: they take a line-A exception on an
# IceDrake V4. Must stay undefined when off, not defined as 0, because
# vasm's ifd tests definedness only.
APOLLOON ?= 0
ifeq ($(APOLLOON),1)
VASMCPU_080 += -DAPOLLOON=1
endif
VASMCPU_020 = -m68020 -D__68020__=1
VASMCPU_000 = -m68000

# Directories
SRCDIR = src
DISTDIR = dist
OUTDIR = $(DISTDIR)/l
OUTDIR_080 = $(OUTDIR)/68080
OUTDIR_020 = $(OUTDIR)/68020
OUTDIR_000 = $(OUTDIR)/68000

# ptable.library repo (override PTABLE= to point at a local checkout). Bundled
# into the release LIBS: so whole-disk auto-detect works without it in ROM.
PTABLE ?= extern/ptable
PTABLE_VERSION_FILE = $(PTABLE)/dist/ptable.version
PTABLE_LSPTRES_VERSION_FILE = $(PTABLE)/dist/lsptres.version

# Outside the image make runs the goals in TOOLCHAIN_IMAGE, pulled when the registry
# has a newer one; the checkout, PTABLE and their git dirs are mounted at their paths
ifeq ($(wildcard /usr/share/amiga-toolchain/toolchain.json),)
GOALS  := $(filter-out test-integration test-stress,$(or $(MAKECMDGOALS),all))
gitdir  = $(shell d=$$(git -C $(1) rev-parse --git-common-dir 2>/dev/null) && cd $(1) && cd "$$d" && pwd)
MOUNTS := $(sort $(filter-out $(CURDIR) $(CURDIR)/%,$(call gitdir,.) $(abspath $(PTABLE)) $(call gitdir,$(PTABLE))))
ifneq ($(GOALS),)
.PHONY: $(GOALS)
$(firstword $(GOALS)):
	@podman run --rm --pull=newer --security-opt label=disable -v $(CURDIR):$(CURDIR) -w $(CURDIR) \
		$(foreach d,$(MOUNTS),-v $(d):$(d)) -e CI_SUFFIX $(TOOLCHAIN_IMAGE) make $(MAKEOVERRIDES) $(GOALS)
$(wordlist 2,$(words $(GOALS)),$(GOALS)):
	@:
endif

# Integration suite: the guest tools built in TOOLCHAIN_IMAGE, then
# tests/integration/run.py in the amiga-winuae image of each OS in IT_OS, side
# by side, each into IT_WORK/<os>.log, printed when all are done. Needs the
# build (make). IT_WORK is the run directory, IT
# passes options to run.py. The AmigaOS images are built locally.
IT_OS ?= 3.2.3-a1200 3.1-a1200 3.2.3-a600 3.1-a600 aros apolloos
IT_IMAGE_3.2.3-a1200 = localhost/amiga-winuae-amigaos:3.2.3
IT_IMAGE_3.1-a1200 = localhost/amiga-winuae-amigaos:3.1
IT_IMAGE_3.2.3-a600 = localhost/amiga-winuae-amigaos:3.2.3
IT_IMAGE_3.1-a600 = localhost/amiga-winuae-amigaos:3.1
IT_IMAGE_aros = ghcr.io/pulchart/amiga-winuae-aros:latest
IT_IMAGE_apolloos = ghcr.io/pulchart/amiga-winuae-apolloos:latest
IT_WORK := build/integration/$(shell date +%Y%m%d-%H%M%S)
# $(1): run.py options after IT
define it_run
	@podman run --rm --pull=newer --security-opt label=disable -v $(CURDIR):$(CURDIR) -w $(CURDIR) \
		$(foreach d,$(MOUNTS),-v $(d):$(d)) -e CI_SUFFIX $(TOOLCHAIN_IMAGE) make $(MAKEOVERRIDES) smoke noreq nodisk stage
	@mkdir -p $(IT_WORK); $(foreach os,$(IT_OS),{ podman run --rm --pull=newer \
		--security-opt label=disable -v $(CURDIR):$(CURDIR) -w $(CURDIR) \
		-v $(abspath $(IT_WORK)):$(abspath $(IT_WORK)) \
		$(IT_IMAGE_$(os)) python3 $(TESTDIR)/integration/run.py --os $(os) \
		--work $(abspath $(IT_WORK))/$(os) $(IT) $(1) >$(IT_WORK)/$(os).log 2>&1; \
		echo $$? >$(IT_WORK)/$(os).rc; } &) wait; rc=0; \
		for os in $(IT_OS); do cat $(IT_WORK)/$$os.log; [ "$$(cat $(IT_WORK)/$$os.rc)" = 0 ] || rc=1; done; exit $$rc
endef
.PHONY: test-integration test-stress
test-integration:
	$(call it_run,)
# the stress_ scenarios on disks; stress_fat12 (floppy) with test-integration IT="--scenario stress_fat12"
test-stress:
	$(call it_run,--scenario stress_fat16 --scenario stress_fat32 --scenario stress_exfat)
else

# Files: Driver
SOURCE = $(SRCDIR)/fat95.s
VARS_INC = $(SRCDIR)/fat95_vars.i
TARGET_080 = $(OUTDIR_080)/fat95
TARGET_020 = $(OUTDIR_020)/fat95
TARGET_000 = $(OUTDIR_000)/fat95
DRIVER_TARGETS = $(TARGET_080) $(TARGET_020) $(TARGET_000)

# Files: Tools
SOURCE_INSTALL95 = $(SRCDIR)/install95.s
TARGET_INSTALL95 = $(OUTDIR)/install95

SOURCE_DD = $(SRCDIR)/dd.s
TARGET_DD = dist/c/dd

SOURCE_DEBUG95 = $(SRCDIR)/debug95.s
TARGET_DEBUG95 = dist/c/debug95

SOURCE_SETFILESIZE = $(SRCDIR)/setfilesize.s
TARGET_SETFILESIZE = dist/c/SetFileSize

SOURCE_BOOT95 = $(SRCDIR)/boot95.s
TARGET_BOOT95 = dist/c/boot95

SOURCE_LSFSRES = $(SRCDIR)/lsfsres.s
TARGET_LSFSRES = dist/c/lsfsres

# Files: Release
RELEASE_NAME = fat95.v$(VERSION)
ARCHIVE_NAME = $(RELEASE_NAME).lha
README_NAME = $(RELEASE_NAME).readme
README_TEMPLATE = dist.readme.in
LHA = lha

# ============================================================
# Build targets
# ============================================================

# Default target: build both CPU tiers + all tools
all: version-readme $(DRIVER_TARGETS) $(TARGET_INSTALL95) $(TARGET_DD) $(TARGET_DEBUG95) $(TARGET_SETFILESIZE) $(TARGET_BOOT95) $(TARGET_LSFSRES)

# Every version and date (CI_SUFFIX too) and RECORDLOCKING, rewritten only when one changes,
# so whatever depends on them rebuilds
VERSION_STAMP = .version-stamp
.PHONY: FORCE
FORCE:

$(VERSION_STAMP): FORCE
	$(Q)echo "$(VERSION) $(DATE) $(foreach c,$(COMPONENTS),$($(c)_VERSION) $($(c)_DATE)) $(RECORDLOCKING)" > $(VERSION_STAMP).tmp
	$(Q)if ! cmp -s $(VERSION_STAMP).tmp $(VERSION_STAMP) 2>/dev/null; then \
		mv $(VERSION_STAMP).tmp $(VERSION_STAMP); \
	else \
		rm -f $(VERSION_STAMP).tmp; \
	fi

# Build ptable.library (small, full) + lsptres in the ptable repo and stage the
# built artifacts into dist/ for the release; nothing ptable-owned is rebuilt
# here, so every release ships the ptable-built bytes. Phony; a missing
# $(PTABLE) is a soft skip.
.PHONY: ptable-bundle
ptable-bundle:
	$(Q)if [ -f "$(PTABLE)/Makefile" ]; then \
		$(MAKE) -C "$(PTABLE)" all guides >/dev/null; \
		for f in $(PLIB_FLAVORS); do \
			mkdir -p dist/libs/$$f; \
			cp "$(PTABLE)/dist/$$f/ptable.library" dist/libs/$$f/; \
		done; \
		mkdir -p dist/c $(GUIDE_OUTPUT_DIR); \
		cp "$(PTABLE)/dist/c/lsptres" dist/c/lsptres; \
		cp "$(PTABLE)/dist/docs/lsptres.guide" $(GUIDE_OUTPUT_DIR)/; \
		echo "  bundled ptable.library (small, full) + lsptres from $(PTABLE)"; \
	else \
		echo "  NOTE: $(PTABLE) absent - ptable.library / lsptres not bundled"; \
	fi

# Move the ptable checkout to its upstream tip and rebuild everything that
# bundles it. Uses the branch tip rather than "git submodule update": if the
# recorded commit was orphaned by an upstream history rewrite, restoring the
# pin would fail. Leaves the result uncommitted for review. Phony; a $(PTABLE)
# that is not a git checkout is a soft skip.
.PHONY: ptable-sync
ptable-sync:
	$(Q)if [ -e "$(PTABLE)/.git" ]; then \
		git -C "$(PTABLE)" fetch origin; \
		git -C "$(PTABLE)" checkout --detach origin/master; \
		$(MAKE) all; \
		echo "  ptable synced to $$(git -C "$(PTABLE)" rev-parse --short HEAD) ($$(cat $(PTABLE_VERSION_FILE)))"; \
		echo "  review, then commit $(PTABLE) with the rebuilt dist/ artifacts"; \
	else \
		echo "  NOTE: $(PTABLE) is not a git checkout - nothing to sync"; \
	fi

# version-readme reads the ptable stamps for the PLIB/LSPTRES component versions,
# so the bundle (which builds them) must run first.
version-readme: ptable-bundle
	$(Q)sed -i '0,/^## [0-9]\{8\}[^[:space:]]*/s/^## [0-9]\{8\}[^[:space:]]*/## $(VERSION)/' docs/changes.md
	$(Q)block="_Components in this release_:\n\n$$(CI_SUFFIX='$(CI_SUFFIX)' sh tools/components.sh md $(COMPONENT_ARGS))"; \
	awk -v block="$$block" ' \
	    /<!-- COMPONENTS:BEGIN -->/{print; print block; in_block=1; next} \
	    /<!-- COMPONENTS:END -->/{in_block=0} \
	    !in_block' docs/changes.md > docs/changes.md.tmp && mv docs/changes.md.tmp docs/changes.md
	$(Q)echo "  CHANGES topmost header + components updated to $(VERSION) ($(DATE))"

# Version include file generation
# Parameters: 1=file, 2=name, 3=major, 4=minor, 5=version, 6=macro_name, 7=date, 8=add_lf_null
COMMA := ,
define gen_version_inc
	$(Q)echo "  VERSION $(2) $(5)" >&2
	$(Q)echo "; Auto-generated by Makefile." > $(1)
	$(if $(3),$(Q)echo "FILE_VERSION	= $(3)" >> $(1))
	$(if $(4),$(Q)echo "FILE_REVISION	= $(4)" >> $(1))
	$(Q)echo "$(6)	macro" >> $(1)
	$(Q)echo "	dc.b	\"\$$VER: $(2) $(5) ($(7))\"$(if $(8),$(COMMA) LF$(COMMA) 0)" >> $(1)
	$(Q)echo "	endm" >> $(1)
	$(Q)echo "VER_NUMBER	macro" >> $(1)
	$(Q)echo "	dc.b	\"$(5)\"" >> $(1)
	$(Q)echo "	endm" >> $(1)
endef

# Generate version include files
# fat95 uses a custom rule to emit a CPU-tier tag ([68080] / [68020] /
# [68000]) in the VERSION_STRING, selected at assembly time via
# nested `ifd __68080__` / `ifd __68020__`.
$(VERSION_FAT95_INC): $(VERSION_STAMP)
	$(Q)echo "  VERSION fat95 $(FAT95_VERSION)" >&2
	$(Q)echo "; Auto-generated by Makefile." > $@
	$(Q)echo "FILE_VERSION	= $(FAT95_MAJOR)" >> $@
	$(Q)echo "FILE_REVISION	= $(FAT95_MINOR)" >> $@
	$(Q)echo "VERSION_STRING	macro" >> $@
	$(Q)echo "	ifd	__68080__" >> $@
	$(Q)echo "	dc.b	\"\$$VER: fat95 $(FAT95_VERSION) ($(FAT95_DATE)) [68080]\"" >> $@
	$(Q)echo "	else" >> $@
	$(Q)echo "	ifd	__68020__" >> $@
	$(Q)echo "	dc.b	\"\$$VER: fat95 $(FAT95_VERSION) ($(FAT95_DATE)) [68020]\"" >> $@
	$(Q)echo "	else" >> $@
	$(Q)echo "	dc.b	\"\$$VER: fat95 $(FAT95_VERSION) ($(FAT95_DATE)) [68000]\"" >> $@
	$(Q)echo "	endc" >> $@
	$(Q)echo "	endc" >> $@
	$(Q)echo "	endm" >> $@

$(VERSION_INSTALL95_INC): $(VERSION_STAMP)
	$(call gen_version_inc,$@,install95,$(INSTALL95_MAJOR),$(INSTALL95_MINOR),$(INSTALL95_VERSION),VER_STRING,$(INSTALL95_DATE),1)

$(VERSION_DD_INC): $(VERSION_STAMP)
	$(call gen_version_inc,$@,dd,,,$(DD_VERSION),VER_STRING,$(DD_DATE),1)

$(VERSION_DEBUG95_INC): $(VERSION_STAMP)
	$(call gen_version_inc,$@,debug95,,,$(DEBUG95_VERSION),VER_STRING,$(DEBUG95_DATE),1)

$(VERSION_SETFILESIZE_INC): $(VERSION_STAMP)
	$(call gen_version_inc,$@,SetFileSize,,,$(SETFILESIZE_VERSION),VER_STRING,$(SETFILESIZE_DATE),1)

$(VERSION_BOOT95_INC): $(VERSION_STAMP)
	$(call gen_version_inc,$@,boot95,$(BOOT95_MAJOR),$(BOOT95_MINOR),$(BOOT95_VERSION),VER_STRING,$(BOOT95_DATE),1)

$(VERSION_LSFSRES_INC): $(VERSION_STAMP)
	$(call gen_version_inc,$@,lsfsres,,,$(LSFSRES_VERSION),VER_STRING,$(LSFSRES_DATE),1)

# Build fat95 handler, Apollo 68080 tier
$(TARGET_080): $(SOURCE) $(VARS_INC) $(VERSION_FAT95_INC) tools/parse_debug95.py
	$(Q)python3 tools/parse_debug95.py --check --vars $(VARS_INC) --source $(SOURCE)
	$(Q)mkdir -p $(OUTDIR_080)
	$(Q)echo "  VASM    $@ [68080]"
	$(Q)vasmm68k_mot $(VASMFLAGS) $(HANDLERFLAGS) $(VASMCPU_080) -o $@ $<
	$(Q)echo "          $$(stat -c%s $@) bytes, md5:$$(md5sum $@ | cut -c1-8)"

# Build fat95 handler, 68020+ tier
$(TARGET_020): $(SOURCE) $(VARS_INC) $(VERSION_FAT95_INC) tools/parse_debug95.py
	$(Q)python3 tools/parse_debug95.py --check --vars $(VARS_INC) --source $(SOURCE)
	$(Q)mkdir -p $(OUTDIR_020)
	$(Q)echo "  VASM    $@ [68020+]"
	$(Q)vasmm68k_mot $(VASMFLAGS) $(HANDLERFLAGS) $(VASMCPU_020) -o $@ $<
	$(Q)echo "          $$(stat -c%s $@) bytes, md5:$$(md5sum $@ | cut -c1-8)"

# Build fat95 handler, 68000 tier
$(TARGET_000): $(SOURCE) $(VARS_INC) $(VERSION_FAT95_INC) tools/parse_debug95.py
	$(Q)python3 tools/parse_debug95.py --check --vars $(VARS_INC) --source $(SOURCE)
	$(Q)mkdir -p $(OUTDIR_000)
	$(Q)echo "  VASM    $@ [68000]"
	$(Q)vasmm68k_mot $(VASMFLAGS) $(HANDLERFLAGS) $(VASMCPU_000) -o $@ $<
	$(Q)echo "          $$(stat -c%s $@) bytes, md5:$$(md5sum $@ | cut -c1-8)"

# Build tools (single tier: 68000)
$(TARGET_INSTALL95): $(SOURCE_INSTALL95) $(VERSION_INSTALL95_INC)
	$(Q)mkdir -p $(OUTDIR)
	$(Q)echo "  VASM    $@"
	$(Q)vasmm68k_mot $(VASMFLAGS) $(VASMCPU_000) -o $@ $<
	$(Q)echo "          $$(stat -c%s $@) bytes, md5:$$(md5sum $@ | cut -c1-8)"

$(TARGET_DD): $(SOURCE_DD) $(VERSION_DD_INC) $(SRCDIR)/paging.i
	$(Q)mkdir -p c
	$(Q)echo "  VASM    $@"
	$(Q)vasmm68k_mot $(VASMFLAGS) $(VASMCPU_000) -o $@ $<
	$(Q)echo "          $$(stat -c%s $@) bytes, md5:$$(md5sum $@ | cut -c1-8)"

$(TARGET_DEBUG95): $(SOURCE_DEBUG95) $(VERSION_DEBUG95_INC)
	$(Q)mkdir -p c
	$(Q)echo "  VASM    $@"
	$(Q)vasmm68k_mot $(VASMFLAGS) $(VASMCPU_000) -o $@ $<
	$(Q)echo "          $$(stat -c%s $@) bytes, md5:$$(md5sum $@ | cut -c1-8)"

$(TARGET_SETFILESIZE): $(SOURCE_SETFILESIZE) $(VERSION_SETFILESIZE_INC)
	$(Q)mkdir -p c
	$(Q)echo "  VASM    $@"
	$(Q)vasmm68k_mot $(VASMFLAGS) $(VASMCPU_000) -o $@ $<
	$(Q)echo "          $$(stat -c%s $@) bytes, md5:$$(md5sum $@ | cut -c1-8)"

$(TARGET_BOOT95): $(SOURCE_BOOT95) $(VERSION_BOOT95_INC)
	$(Q)mkdir -p c
	$(Q)echo "  VASM    $@"
	$(Q)vasmm68k_mot $(VASMFLAGS) $(VASMCPU_000) -o $@ $<
	$(Q)echo "          $$(stat -c%s $@) bytes, md5:$$(md5sum $@ | cut -c1-8)"

$(TARGET_LSFSRES): $(SOURCE_LSFSRES) $(VERSION_LSFSRES_INC) $(SRCDIR)/paging.i
	$(Q)mkdir -p c
	$(Q)echo "  VASM    $@"
	$(Q)vasmm68k_mot $(VASMFLAGS) $(VASMCPU_000) -o $@ $<
	$(Q)echo "          $$(stat -c%s $@) bytes, md5:$$(md5sum $@ | cut -c1-8)"

# Convenience phonies per tier
fat95: $(DRIVER_TARGETS)
fat95-080: $(TARGET_080)
fat95-020: $(TARGET_020)
fat95-000: $(TARGET_000)
install95: $(TARGET_INSTALL95)
dd: $(TARGET_DD)
debug95: $(TARGET_DEBUG95)
setfilesize: $(TARGET_SETFILESIZE)
boot95: $(TARGET_BOOT95)
lsfsres: $(TARGET_LSFSRES)

# ============================================================
# Test targets
# ============================================================
# Fast emulated checks; see tests/README.md.
TEST_CHECKS = lsfsres_paging.py audit_ptable_check.py audit_extenddir_check.py

# ruff over the tracked Python files (rules in ruff.toml), yamllint over the YAML files.
lint:
	$(Q)ruff check $$(git ls-files '*.py')
	$(Q)ruff format --check $$(git ls-files '*.py')
	$(Q)yamllint -s $$(git ls-files '*.yaml' '*.yml')

# smoke: guest tool of the integration suite, not shipped.
SOURCE_SMOKE = tools/smoke.c
TARGET_SMOKE = build/tools/smoke
smoke: $(TARGET_SMOKE)
$(TARGET_SMOKE): $(SOURCE_SMOKE) Makefile
	$(Q)mkdir -p $(dir $@)
	$(Q)echo "  VBCC    $@"
	$(Q)vc +aos68k -O2 -c99 -I$(NDK)/Include_H -o $@ $< -lamiga

# noreq: guest tool of the integration suite, not shipped.
SOURCE_NOREQ = tools/noreq.asm
TARGET_NOREQ = build/tools/noreq
noreq: $(TARGET_NOREQ)
$(TARGET_NOREQ): $(SOURCE_NOREQ) Makefile
	$(Q)mkdir -p $(dir $@)
	$(Q)echo "  VASM    $@"
	$(Q)vasmm68k_mot -quiet $(VASMFLAGS) $(VASMCPU_000) -o $@ $<

# nodisk: guest tool of the integration suite, not shipped.
SOURCE_NODISK = tools/nodisk.c
TARGET_NODISK = build/tools/nodisk
nodisk: $(TARGET_NODISK)
$(TARGET_NODISK): $(SOURCE_NODISK) Makefile
	$(Q)mkdir -p $(dir $@)
	$(Q)echo "  VBCC    $@"
	$(Q)vc +aos68k -O2 -c99 -I$(NDK)/Include_H -o $@ $< -lamiga

# Integration suite: runs outside the toolchain image, see above.
test-integration test-stress:
	@echo "make $@ runs the amiga-winuae images, call it outside the toolchain image" >&2; exit 1

# Must also run when vasm is missing.
check-test-deps:
	$(Q)python3 $(TESTDIR)/deps.py

test:
	$(Q)for cpu in $(TEST_CPUS); do \
		echo "  TEST    unittest [$$cpu]"; \
		FAT95_TEST_CPU=$$cpu python3 -m unittest discover -s $(TESTDIR) $(TESTFLAGS) || exit 1; \
		for check in $(TEST_CHECKS); do \
			echo "  CHECK   $$check [$$cpu]"; \
			FAT95_TEST_CPU=$$cpu python3 $(TESTDIR)/$$check $(TESTQUIET) || exit 1; \
		done; \
	done

# Optional image tests; missing dependencies are errors when requested.
test-amifuse: $(TARGET_020)
	$(Q)python3 -c 'import amifuse' >/dev/null 2>&1 || { \
		echo "ERROR: amifuse is not installed, so this tier cannot run"; \
		echo "       the amiga-toolchain image has it; make runs the tests there"; \
		echo "       run 'make check-test-deps' for the full list"; \
		exit 1; \
	}
	$(Q)python3 $(TESTDIR)/amifuse_suite.py --cycles $(AMIFUSE_CYCLES)
	$(Q)python3 $(TESTDIR)/amifuse_media.py --suite
	$(Q)python3 $(TESTDIR)/amifuse_format.py
	$(Q)python3 $(TESTDIR)/amifuse_exfat.py
	$(Q)python3 $(TESTDIR)/amifuse_fat_names.py
	$(Q)python3 $(TESTDIR)/amifuse_full_dir.py
	$(Q)python3 $(TESTDIR)/amifuse_short_write.py
	$(Q)python3 $(TESTDIR)/amifuse_dosrules.py
	$(Q)python3 $(TESTDIR)/amifuse_metadata.py
	$(Q)python3 $(TESTDIR)/amifuse_seek.py
	$(Q)python3 $(TESTDIR)/amifuse_faults.py

# Per-test inventory in tests/INVENTORY.md, built from the docstrings
test-list-update:
	$(Q)python3 $(TESTDIR)/list_tests.py
	$(Q)echo "Updated: $(TESTDIR)/INVENTORY.md"

# ============================================================
# Release targets
# ============================================================

# List of all tools for checksum generation (tool_name:target_file:version:date pairs)
# fat95 is listed twice, once per CPU tier, so both appear in the readme.
TOOLS = $(foreach c,$(COMPONENTS),$(call _artifact_entries,$(c)))
TOOLS_TARGETS = $(DRIVER_TARGETS) $(TARGET_INSTALL95) $(TARGET_DD) $(TARGET_DEBUG95) $(TARGET_SETFILESIZE) $(TARGET_BOOT95) $(TARGET_LSFSRES)

# Generate readme from template
$(README_NAME): $(README_TEMPLATE) $(TOOLS_TARGETS)
	@echo "Generating $(README_NAME) from template..."
	@# Generate checksum sections for all tools
	@tool_checksums=""; \
	for tool_info in $(TOOLS); do \
		tool_name=$$(echo "$$tool_info" | cut -d: -f1); \
		tool_target=$$(echo "$$tool_info" | cut -d: -f2); \
		tool_version=$$(echo "$$tool_info" | cut -d: -f3); \
		tool_date=$$(echo "$$tool_info" | cut -d: -f4); \
		if [ -f "$$tool_target" ]; then \
			tool_size=$$(stat -c%s "$$tool_target" 2>/dev/null || echo 0); \
			tool_md5=$$(md5sum "$$tool_target" 2>/dev/null | cut -d' ' -f1 || echo "N/A"); \
			tool_sha256=$$(sha256sum "$$tool_target" 2>/dev/null | cut -d' ' -f1 || echo "N/A"); \
			tool_checksums="$$tool_checksums$$tool_name $$tool_version ($$tool_date) ($$tool_size bytes):\n  MD5:    $$tool_md5\n  SHA256: $$tool_sha256\n\n"; \
		fi; \
	done; \
	sed -e "s|@VERSION@|$(VERSION)|g" \
		-e "s|@DATE@|$(DATE)|g" \
		-e "s|@COMPONENT_VERSIONS@|$(COMPONENT_VERSIONS_NL)|" \
		-e "s|@TOOL_CHECKSUMS@|$$tool_checksums|" \
		$(README_TEMPLATE) > $@
	@echo "Generated: $@"

# Generate readme only
readme: $(README_NAME)

# Check if lha is installed
check-lha:
	@command -v $(LHA) >/dev/null 2>&1 || { echo "ERROR: lha not found (sudo dnf install lha)"; exit 1; }

# Create Aminet-compatible LHA release
# Archive tree: binaries, Installer scripts and the laid-out icons/ tree.
STAGE   = build/stage
INSTALL = install
LOCALES       = english cestina dansk deutsch espanol francais greek italiano magyar nederlands norsk polski portugues russian svenska turkce

# LhA on the Amiga turns the file modes into protection bits, programs need e
stage: version-readme all $(README_NAME) guide
	$(Q)rm -rf $(STAGE)
	$(Q)mkdir -p $(STAGE)/fat95/c $(STAGE)/fat95/src $(STAGE)/fat95/docs $(STAGE)/fat95/locale
	$(Q)for c in $(CPUS); do mkdir -p $(STAGE)/fat95/l/$$c; cp $(OUTDIR)/$$c/fat95 $(STAGE)/fat95/l/$$c/; done
	$(Q)cp $(TARGET_INSTALL95) $(STAGE)/fat95/l/
	$(Q)cp dist/c/* $(STAGE)/fat95/c/
	$(Q)cp src/*.s src/*.i $(STAGE)/fat95/src/
	$(Q)cp $(README_NAME) $(STAGE)/fat95/fat95.readme
	$(Q)cp LICENSE $(STAGE)/fat95/
	$(Q)cp -r dist/libs $(STAGE)/fat95/
	$(Q)cp $(GUIDE_FAT95) $(GUIDE_CHANGES) $(GUIDE_DD) $(GUIDE_LSFSRES) $(GUIDE_DEBUG95) $(STAGE)/fat95/docs/
	$(Q)[ ! -f $(GUIDE_LSPTRES) ] || cp $(GUIDE_LSPTRES) $(STAGE)/fat95/docs/
	$(Q)for l in $(LOCALES); do cp dist/locale/$$l $(STAGE)/fat95/locale/; done
	$(Q)cp -r dist/DOSDrivers $(STAGE)/fat95/
	$(Q)cp -r icons/. $(STAGE)/
	$(Q)[ -f $(PTABLE)/install/common.inc ] || { echo "ERROR: $(PTABLE) has no install/; build with PTABLE=<amigaos-ptable checkout>"; exit 1; }
	$(Q)cat $(INSTALL)/fat95.head $(PTABLE)/install/common.inc $(INSTALL)/language.inc $(INSTALL)/fat95.pre \
	    $(PTABLE)/install/ptable.inc $(INSTALL)/fat95.post $(INSTALL)/fat95.tail | sed $(INSTALL_SED) > $(STAGE)/fat95/Install
	$(Q)cat $(INSTALL)/language.head $(INSTALL)/language.inc $(INSTALL)/language.tail | sed $(INSTALL_SED) > $(STAGE)/fat95/Language
	$(Q)chmod -R u=rwX,go=rX $(STAGE)
	$(Q)chmod 755 $(STAGE)/fat95/c/* $(STAGE)/fat95/l/*/fat95 $(STAGE)/fat95/l/install95 $(STAGE)/fat95/libs/*/*/ptable.library

release: check-lha stage
	@echo "Creating $(ARCHIVE_NAME)..."
	@rm -f "$(ARCHIVE_NAME)"
	@cd $(STAGE) && LC_ALL=C $(LHA) c "../../$(ARCHIVE_NAME)" fat95 fat95.info >/dev/null
	@echo "Created: $(ARCHIVE_NAME)" && $(LHA) l "$(ARCHIVE_NAME)"
	@echo ""; echo "For Aminet upload:"; echo "  1. $(ARCHIVE_NAME)"; echo "  2. $(README_NAME)"

# ============================================================
# Utility targets
# ============================================================

# Clean build artifacts
clean:
	rm -rf build
	rm -f $(DRIVER_TARGETS) $(TARGET_INSTALL95) $(TARGET_DD) $(TARGET_DEBUG95) $(TARGET_SETFILESIZE) $(TARGET_BOOT95) $(TARGET_LSFSRES)
	rm -f $(VERSION_FAT95_INC) $(VERSION_INSTALL95_INC) $(VERSION_DD_INC) $(VERSION_DEBUG95_INC) $(VERSION_SETFILESIZE_INC) $(VERSION_BOOT95_INC) $(VERSION_LSFSRES_INC) $(VERSION_STAMP)
	rm -rf dist/libs dist/c/lsptres $(GUIDE_LSPTRES)
	$(Q)[ ! -d $(OUTDIR_080) ] || rmdir --ignore-fail-on-non-empty $(OUTDIR_080)
	$(Q)[ ! -d $(OUTDIR_020) ] || rmdir --ignore-fail-on-non-empty $(OUTDIR_020)
	$(Q)[ ! -d $(OUTDIR_000) ] || rmdir --ignore-fail-on-non-empty $(OUTDIR_000)

# Clean everything including release files
distclean: clean
	rm -f fat95*.readme fat95*.readme.info fat95*.lha

# Show help
help:
	@echo "Usage: make [V=1] [target]"
	@echo ""
	@echo "Build targets:"
	@echo "  all         - Build fat95 (both CPU tiers) + all tools (default)"
	@echo "  fat95       - Build fat95 (both CPU tiers) only"
	@echo "  fat95-020   - Build fat95 68020+ tier only"
	@echo "  fat95-000   - Build fat95 68000 tier only"
	@echo "  install95   - Build install95 tool only"
	@echo "  dd          - Build dd tool only"
	@echo "  debug95     - Build debug95 tool only"
	@echo "  setfilesize - Build SetFileSize tool only"
	@echo "  boot95      - Build boot95 tool only"
	@echo "  lsfsres     - Build lsfsres FileSystem.resource dumper only"
	@echo ""
	@echo "Options:"
	@echo "  V=1                 - Verbose output (show full assembler messages)"
	@echo "  TOOLCHAIN_IMAGE=... - amiga-toolchain image the targets run in"
	@echo "  FAT95_TEST_CPU=68020 - CPU tier for a direct python test run"
	@echo "  TEST_CPUS=68020    - Run make test on one CPU tier"
	@echo "  AMIFUSE_CYCLES=1    - Restart cycles per test-amifuse case (default $(AMIFUSE_CYCLES))"
	@echo ""
	@echo "Test targets:"
	@echo "  test             - All fast checks, both CPU tiers"
	@echo "  test-amifuse     - Handler-in-the-loop suite (needs amifuse, dosfstools, mtools)"
	@echo "  test-list-update - Refresh the inventory in $(TESTDIR)/INVENTORY.md"
	@echo "  check-test-deps  - Report what the test suites need and what is missing"
	@echo "  lint             - ruff check and format check of the tracked Python files"
	@echo "  test-integration - WinUAE integration suite (IT_OS=aros picks OSes, IT= passes options)"
	@echo "  test-stress      - FileSystemStressTest on FAT16, FAT32 and exFAT disks in WinUAE (IT_OS as above)"
	@echo "  smoke            - Build build/tools/smoke for the integration suite"
	@echo "  noreq            - Build build/tools/noreq for the integration suite"
	@echo "  nodisk           - Build build/tools/nodisk for the integration suite"
	@echo ""
	@echo "Documentation targets:"
	@echo "  guide / guides - Generate AmigaGuide documentation"
	@echo ""
	@echo "Dependency targets:"
	@echo "  ptable-sync    - Move $(PTABLE) to its upstream tip and rebuild (uncommitted)"
	@echo ""
	@echo "Release targets:"
	@echo "  version-readme - Update current release notes in docs/changes.md"
	@echo "  readme         - Generate $(README_NAME) from template"
	@echo "  release        - Create Aminet LHA archive + readme"
	@echo ""
	@echo "Utility targets:"
	@echo "  clean     - Remove built files"
	@echo "  distclean - Remove all generated files including readme"
	@echo "  help      - Show this help"
	@echo ""
	@echo "Output files:"
	@echo "  $(TARGET_080) - fat95 handler, Apollo 68080 tier (v$(FAT95_VERSION))"
	@echo "  $(TARGET_020) - fat95 handler, 68020+ tier (v$(FAT95_VERSION))"
	@echo "  $(TARGET_000) - fat95 handler, 68000 tier (v$(FAT95_VERSION))"
	@echo "  $(TARGET_INSTALL95) - install95 tool (v$(INSTALL95_VERSION))"
	@echo "  $(TARGET_DD) - dd tool (v$(DD_VERSION))"
	@echo "  $(TARGET_DEBUG95) - debug95 tool (v$(DEBUG95_VERSION))"
	@echo "  $(TARGET_SETFILESIZE) - SetFileSize tool (v$(SETFILESIZE_VERSION))"
	@echo "  $(TARGET_BOOT95) - boot95 tool (v$(BOOT95_VERSION))"
	@echo "  $(TARGET_LSFSRES) - lsfsres tool (v$(LSFSRES_VERSION))"
	@echo "  $(README_NAME) - Aminet readme"
	@echo "  $(ARCHIVE_NAME) - Aminet release archive"
	@echo ""
	@echo "Release: $(VERSION) ($(DATE)); fat95: $(FAT95_VERSION) ($(FAT95_DATE))"

# ============================================================
# Documentation targets
# ============================================================

# Generate AmigaGuide documentation from Markdown
GUIDE_OUTPUT_DIR = dist/docs
GUIDE_FAT95      = $(GUIDE_OUTPUT_DIR)/fat95.guide
GUIDE_CHANGES    = $(GUIDE_OUTPUT_DIR)/changes.guide
GUIDE_DD         = $(GUIDE_OUTPUT_DIR)/dd.guide
GUIDE_LSFSRES    = $(GUIDE_OUTPUT_DIR)/lsfsres.guide
GUIDE_DEBUG95    = $(GUIDE_OUTPUT_DIR)/debug95.guide
GUIDE_LSPTRES    = $(GUIDE_OUTPUT_DIR)/lsptres.guide

guide guides: $(GUIDE_FAT95) $(GUIDE_CHANGES) $(GUIDE_DD) $(GUIDE_LSFSRES) $(GUIDE_DEBUG95)

$(GUIDE_FAT95): README.md $(VERSION_STAMP)
	$(Q)mkdir -p $(GUIDE_OUTPUT_DIR)
	$(Q)echo "  GUIDE   $@"
	$(Q)md2guide README.md $@ --version $(VERSION) --date $(DATE) --title "fat95" --ver-title "fat95 guide"

$(GUIDE_CHANGES): docs/changes.md Makefile $(VERSION_STAMP)
	$(Q)mkdir -p $(GUIDE_OUTPUT_DIR)
	$(Q)echo "  GUIDE   $@"
	$(Q)md2guide docs/changes.md $@ --version $(VERSION) --date $(DATE) --title "fat95 release notes" --ver-title "fat95 release notes guide"

$(GUIDE_DD): docs/dd.md $(VERSION_STAMP)
	$(Q)mkdir -p $(GUIDE_OUTPUT_DIR)
	$(Q)echo "  GUIDE   $@"
	$(Q)md2guide docs/dd.md $@ --version $(DD_VERSION) --date $(DD_DATE) --title "dd" --ver-title "dd guide"

$(GUIDE_LSFSRES): docs/lsfsres.md $(VERSION_STAMP)
	$(Q)mkdir -p $(GUIDE_OUTPUT_DIR)
	$(Q)echo "  GUIDE   $@"
	$(Q)md2guide docs/lsfsres.md $@ --version $(LSFSRES_VERSION) --date $(LSFSRES_DATE) --title "lsfsres" --ver-title "lsfsres guide"

$(GUIDE_DEBUG95): docs/debug95.md $(VERSION_STAMP)
	$(Q)mkdir -p $(GUIDE_OUTPUT_DIR)
	$(Q)echo "  GUIDE   $@"
	$(Q)md2guide docs/debug95.md $@ --version $(DEBUG95_VERSION) --date $(DEBUG95_DATE) --title "debug95" --ver-title "debug95 guide"

.PHONY: all fat95 fat95-080 fat95-020 fat95-000 install95 dd debug95 setfilesize boot95 lsfsres clean distclean readme release check-lha guide guides help version-readme stage FORCE test test-amifuse test-list-update check-test-deps lint test-integration test-stress smoke noreq nodisk

endif
