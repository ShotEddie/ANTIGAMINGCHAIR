# Anti Gaming Chair (AGC)

**MTA:SA Anticheat · v1.2.2**  
Author: **EDWARD**

---

### English

Built for **Owl Gaming**.  
Made by reversing paid cheats so it actually catches the real shit people use.

**What it checks:**
- Speed / fly / teleport
- Aimbot patterns, rapid fire, wallbang
- Godmode, armor & health abuse
- Ammo exploits & vehicle cheats
- Common hotkeys + money dumps

Players get a suspicion score.  
High score → panel starts screaming + easy kick/ban.

**Panel**  
Web panel for admins. Live detections, evidence, ban/kick/unban.  
Change the password hashes in `config.lua` before using (don't be that guy).

**Setup**
1. Drop the folder in `resources/`
2. Edit `server/config.lua` → put your serials in `adminSerials`
3. `start AGC`

If other scripts teleport players a lot:
```lua
exports.AGC:allowTeleport(player, 6000)
```

**Notes**
- Client-side reports are off by default (safer)
- Join & teleport grace periods exist so legit scripts don't trigger it
- Most thresholds are already tuned, just tweak if needed
