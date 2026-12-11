# Third-party notices and credits

M7C10 is made by iOSVN. It is built from the following projects; each keeps
its own copyright and license. M7C10 as a whole is distributed under the GNU
General Public License v3.0 or later (see LICENSE).

| Project | Author | Used for | License |
| --- | --- | --- | --- |
| [WQ Files](https://github.com/kolbicz/WQFiles) 0.9.51 | kolbicz | The whole base app: file browser, backups, editors, Cache Cleaner, Wi-Fi Sharing, Shortcuts, worse_query access | GPL-3.0-or-later |
| [3105](https://github.com/YangJiiii/3105) (commit a72617e) | YangJiii | Patch (`.3105`) and Wallpaper (`.tendies`) engines and screens, in `M7C/Engine` and `M7C/UI` | GPL-3.0 |
| [worse_query](https://github.com/forcequitOS/worse_query) | Taj C (forcequit) | The sandbox technique, as reimplemented in WQ Files | GPL-3.0-or-later |
| KAMUI | murk-sus | Container enumeration with `fsgetpath`, as done in WQ Files | — |
| [Pocket Poster](https://github.com/leminlimez/Pocket-Poster) / Nugget | leminlimez | The `.tendies` wallpaper package format | GPL-3.0 |

Not included from 3105: its kernel exploit (`kexploit/`, based on Dopamine
research by opa334), `bad_query`, the MobileHouseArrest / FilzaSlop
app-data path, the content repository store, and the hidden attribution
gesture. Those parts, and FilzaSlop (which publishes no license), are
therefore not redistributed by M7C10.

Changes M7C10 makes to the 3105 files are marked at the top of each file.
