/* nodisk: what ACTION_DISK_INFO says about a floppy volume whose disk is
 * taken out before the volume is inhibited, as sagasd.device does with a
 * card, and after the disk is back and the inhibit ends. Takes the disk out
 * of DF1: and puts it back through uaelib (WinUAE). Guest tool of the
 * integration suite, not shipped.
 *
 *   nodisk MS1:
 *
 * Prints one "<step> <DiskType in hex>" line per step: mounted, out,
 * out_inhibited, back_inhibited and back. Exit 20 when not under UAE or
 * without a handler.
 *
 * Build: make nodisk
 */
#include <exec/types.h>
#include <exec/memory.h>
#include <dos/dos.h>
#include <dos/dosextens.h>
#include <proto/exec.h>
#include <proto/dos.h>
#include <stdio.h>

static const char ver[] = "$VER: nodisk 1.0 (18.12.2026)";

typedef ULONG (*UAEFN)(ULONG fn, ULONG a1, ULONG a2);
#define UAELIB 0xF0FF60
#define UAE_INSERTDISK 5 /* name, drive; "" takes the disk out */
#define UAE_GETDISK 14   /* drive, name buffer */
#define DRIVE 1          /* DF1:, the PC floppy of the suite */

static char disk[256];

static void report(struct MsgPort *port, const char *step)
{
    struct InfoData *id = AllocVec(sizeof(*id), MEMF_PUBLIC | MEMF_CLEAR);
    if (id && DoPkt(port, ACTION_DISK_INFO, MKBADDR(id), 0, 0, 0, 0))
        printf("%s %08lx\n", step, (unsigned long)id->id_DiskType);
    else
        printf("%s failed\n", step);
    FreeVec(id);
}

int main(int argc, char **argv)
{
    UAEFN uae = (UAEFN)UAELIB;
    struct MsgPort *port;
    if (argc < 2 || (*(UWORD *)UAELIB & 0xf000) != 0xa000) {
        printf("usage: nodisk <device:>, under UAE\n");
        return 20;
    }
    port = DeviceProc(argv[1]);
    if (!port) {
        printf("no handler for %s\n", argv[1]);
        return 20;
    }
    uae(UAE_GETDISK, DRIVE, (ULONG)disk);
    report(port, "mounted");
    uae(UAE_INSERTDISK, (ULONG) "", DRIVE);
    Delay(150);
    report(port, "out");
    Inhibit(argv[1], DOSTRUE);
    Delay(50);
    report(port, "out_inhibited");
    uae(UAE_INSERTDISK, (ULONG)disk, DRIVE);
    Delay(250);
    report(port, "back_inhibited");
    Inhibit(argv[1], DOSFALSE);
    Delay(150);
    report(port, "back");
    return 0;
}
