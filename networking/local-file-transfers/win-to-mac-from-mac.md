# Transfer files from Win 11 to MacOS using MacOS to initiate the transfer

**Windows 11**
1. Connect the Ethernet cable.
2. Go to **Settings > Network & internet > Ethernet**. Choose **Private network** and note the **IPv4 address**, such as `169.254.XX.XX` (should start with `169.`).
3. Go to **Settings > Network & internet > Advanced network settings > Advanced sharing settings**. Under **Private networks**, turn on **File and printer sharing**.
4. Right-click **Start**, open **Terminal (Admin)**, and run this. It asks you to make up a password; nothing appears as you type.
   ```
   net user macshare * /add
   ```
5. Right-click the folder you want to copy from and choose **Properties > Sharing > Share**. Type `macshare`, click **Add**, leave it on **Read**, then click **Share**.

**macOS 27**
1. In Finder, press **Cmd + K**.
2. Enter `smb://169.254.XX.4XX` (using your PC's address) and click **Connect**.
3. Choose **Registered User**, then enter `macshare` and the password you made up.
4. Pick the shared folder, select your files, and drag them to a folder on your Mac.

**If something goes wrong**
- **The Mac can't find the PC:** recheck Windows steps 2 and 3. If those are right, use the manual addresses from my first reply and connect to `smb://192.168.50.2`.
- **The password is rejected:** enter the name as `PCNAME\macshare`. Your PC's name is under **Settings > System > About**.
- **A big folder is slow to open:** one user found that macOS 27's Finder still struggles with around 9,000 to 10,000 items in a folder. Drag the whole parent folder across instead of opening it.

You may see advice to turn off SMB signing or password-protected sharing. You shouldn't need either, and both make the PC less secure.

**When you're done**, eject the share in Finder, stop sharing the folder, and run `net user macshare /delete` in Terminal (Admin).
