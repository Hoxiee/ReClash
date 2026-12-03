# Kill switch

The desktop kill switch blocks all traffic outside RainClash's TUN, so nothing leaks if the tunnel drops. It exists on Linux and Windows and needs TUN and the Helper.

macOS has no kill switch. Android uses the system Always-on VPN with **Block connections without VPN**; see [On Android](README.md#on-android).

## Where to find it

Open **Tools → Network** and find the **Kill switch** section. The same control is on the [site lock](README.md) page. Its status reads **Waiting for TUN**, **Armed** or **Blocking**.

## What it blocks

The block is strict. While the kill switch is armed, all traffic outside RainClash's TUN is blocked, including addresses the TUN excludes, such as route exclusions and bypassed private networks. Allowed outside the TUN:

- loopback;
- the Core itself, so it can reach its servers;
- DHCP and link-local traffic;
- the local network, while **Allow local network** is on (the default).

> [!WARNING]
> Another VPN running in parallel loses internet too while the kill switch is armed.

## When it is armed

In the standard mode the kill switch arms when TUN comes up during a run, not when the Core starts or RainClash launches. Once armed it stays armed through a crash, a Core restart, recovery and the relaunch after an app update. It is lifted when you stop deliberately: turn the proxy off, turn TUN off, or quit RainClash normally. A reboot lifts it too, and on Windows so does signing out, since Fast Startup keeps the session across a shutdown.

A stop through a URL scheme link or the diagnostics stop action does not lift it; use **Unblock**.

**Also block while RainClash is stopped** is the always mode. The computer then has no internet whenever RainClash's TUN is not running, including after RainClash is removed, unless you remove the Helper first. Turning it on asks for confirmation.

## The dashboard notice

When the kill switch blocks and no TUN is running, the dashboard shows **Kill switch is blocking the internet** with **Start** and, in the standard mode, **Unblock**.

## On Linux

The Helper keeps the rules in its own nftables table `inet rainclash_killswitch_<uid>`, where `<uid>` is the output of `id -u`. It needs the `nftables` package. Inspect the table with:

```sh
sudo nft list table inet rainclash_killswitch_<uid>
```

If the Helper cannot determine its own cgroup, it refuses to install the block and the status reports a firewall failure, rather than blocking the Core too.

A restarted Helper restores the table before RainClash connects to it; after a reboot only the always mode blocks from boot. If something wipes the firewall, the Helper applies the table again within about 10 seconds.

In an emergency use **Tools → Core → Remove Helper**, or turn the kill switch off in the settings.

## On Windows

The kill switch is a set of persistent Windows Filtering Platform filters under RainClash's own provider. In an emergency run `RainClashService.exe lift-site-lock` from the RainClash folder in an administrator terminal: it stops the Helper and removes the site lock and kill switch filters.
