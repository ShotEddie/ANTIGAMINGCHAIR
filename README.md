# Anti Gaming Chair (AGC)


**MTA:SA Anticheat · v1.2.2**  

**This project is discontinued.**  
No more updates will be released. Feel free to modify, improve, or break it however you want.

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

**Commands**

| Command | Description |
|---------|-------------|
| `/agc` or `/antigamingchair` | Opens the panel |
| `/agclog` | Opens the login dialog for the panel |
| `/agclog [password]` | Tries to log in with the given password |
| `/agcreport [player] [reason]` | Submit a ban request (for reporters) |

**Panel**  
The panel has a cyberpunk design and is fully written in HTML/CSS/JS.  
You can resize it, add effects, change colors, or completely restyle it.  
Lots of customization options are available — just dig into the files in `client/panel/`.
Web panel for admins. Live detections, evidence, ban/kick/unban.  
Change the password hashes in `config.lua` before using (don't be that guy).

**Setup**
1. Drop the folder in `resources/`
2. Edit `server/config.lua` → put your serials in `adminSerials`
3. `start AGC`

**Login Security**  
All panel passwords are stored as **bcrypt** hashes.  
They cannot be cracked or reversed.

To change the username or password, you must generate new bcrypt hashes and replace these values in `server/config.lua`:

```lua
panelSecretHash = "$2y$12$O8VN33f2w2BVFzf3ZaouMOnHovv0Atj3T.APaU.Bs4Aayy2ejELO6",
panelOwnerHash  = "$2y$12$3N.SF8kEFdB4uQ2q6UE3XuGF2M2fN7zjbtCclWh1XPJYa.JL7xBsO",
panelPasswordHash = "$2y$12$jyBIx.tTNM.Q7JRLEYRBoOuPcOa71XLCvUoHX6vn8luqV3Y3qmbki",
```
- You can generate bcrypt hashes from any online bcrypt generator website.

**Notes**
- Client-side reports are off by default (safer)
- Join & teleport grace periods exist so legit scripts don't trigger it
- Most thresholds are already tuned, just tweak if needed
- This version has no proper polished UI yet

### Credits
Lua code was written with assistance from **@Claude** and **@DeepSeek**.
