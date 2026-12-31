# GrymRprs Deadhand

**Telemetry and Update AIO**

One PowerShell script that shuts up Windows telemetry **and** puts a leash on
Windows Update — then puts it all back exactly how it was when you say so. No
burning bridges. Everything's reversible, and there's a look-don't-touch
dry-run so you can case the joint before you pull anything.

Built for Windows 10 and 11.

---

## What it actually does

Two switches, run independent of each other:

**Telemetry : BLOCK / RESTORE**
- Puts the phone-home services on ice — `DiagTrack`, `dmwappushservice`,
  `diagnosticshub.standardcollector.service`
- Disables the feeder tasks (Compatibility Appraiser, CEIP, Feedback/Siuf)
- Sets `AllowTelemetry = 0`
- Drops ~32 telemetry addresses into a sinkhole block in your `hosts` file
  (pointed at `0.0.0.0` — the call never connects)

**Windows Update : OFF / ON**
- Stops `wuauserv`, `UsoSvc`, `sedsvc`, and `WaaSMedicSvc` (the "Medic")
- Kills the Update Orchestrator tasks **and** the Medic's
  `PerformRemediation` task — that last one is the whole trick to making
  "off" actually stay off instead of self-healing behind your back
- Sets `NoAutoUpdate = 1`

When you want patches: flip Update **ON**, let it grab them, flip it **OFF**
again.

---

## Why it's safe to run

It writes down how every service was set **before** it touched anything
(`GrymDeadhand.json`), so RESTORE/ON put each one back to its real
setting — not some guess. The `hosts` changes live inside a clearly marked
block, so removing them is surgical and nothing else in your `hosts` file
gets bumped.

Nothing here uninstalls apps or deletes files. Worst case, run RESTORE and ON
and you're back to stock.

---

## How to run it

Right-click the script → **Run with PowerShell** (it'll ask for admin itself),
or from an admin PowerShell:

```powershell
powershell -ExecutionPolicy Bypass -File .\GrymDeadhand.ps1
```

You get a menu:

```
 1) Telemetry      : BLOCK
 2) Telemetry      : RESTORE
 3) Windows Update : OFF
 4) Windows Update : ON
 5) Status
 6) Defender       : PAUSE   (needs Tamper Protection off first)
 7) Defender       : RESTORE
 9) Dry-run        : flip look-don't-touch on/off
 0) Exit
```

**Dry-run first.** Hit `9` to turn it on, then run any move — it shows you
exactly what it *would* change (current setting → intended setting) without
touching a thing. When you like what you see, flip `9` back off and do it for
real.

### Command line (no menu)

```powershell
.\GrymDeadhand.ps1 -Action status
.\GrymDeadhand.ps1 -Action telemetry-off
.\GrymDeadhand.ps1 -Action update-off
.\GrymDeadhand.ps1 -Action update-on
```

Add `-DryRun` to any of those to preview instead of apply.

Every run logs to `GrymDeadhand.log` right next to the script, so there's
always a paper trail.

---

## One honest gap

This kills `DiagTrack` (the telemetry service) and sinkholes the telemetry
**domains**. What it does **not** do is block telemetry at the IP layer —
those IPs move around, and shipping a stale IP blocklist does more harm than
good. If you want that layer too, pair this with a maintained set like
[WindowsSpyBlocker](https://github.com/crazy-max/WindowsSpyBlocker). This
script handles the service/task/policy/DNS side; that handles the raw-IP side.

---

## Credit where it's due

The Update-side approach — especially neutralizing the Medic service **and**
its remediation task so updates stay off — takes its cue from
[Wu10Man](https://github.com/WereDev/Wu10Man). This is a lighter, scriptable,
fully-reversible take on the same idea, with the telemetry sinkhole bolted on.

---

## Fine print

Use it at your own risk. It changes services, scheduled tasks, the registry,
and your `hosts` file — all admin-level stuff. It's all reversible with the
RESTORE and ON moves, but read what a move does (dry-run!) before you commit.
Turning Update off means **you** decide when to patch, so don't forget to.

## License

MIT — free to use, change, and share. Take it apart, figure it out, pass it
around; just keep the copyright line. Free, because folks shouldn't pay for a
hobby. See `LICENSE`.

## Buy me a coffee

Deadhand's free and staying that way. If it saved you a headache and you feel
like tossin' somethin' in the hat, much obliged:
[buymeacoffee.com/GrymsArchive](https://buymeacoffee.com/GrymsArchive)
