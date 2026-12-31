INTERIORS
=========

Version 1.2 (test version)


WHAT IT IS
----------

Shows the doors and interiors around you on the screen, and opens or
unlocks all doors near you.

BE CAREFUL: this version is not finished. Versions 1.0 and 1.1 made the
game lag and crash. Version 1.2 was rewritten to fix that, but it has not
been tried in the game yet. Save your game before you try it.

For OFFLINE story mode only.


WHAT YOU NEED FIRST
-------------------

  - GTA VI, build 1.0.2.1, running with LMB (LarpMoreBetter) 0.9.1
  - VISE 1.2.1, already installed

These are the versions it was made for. Other versions may work, but
nobody has tried them.


HOW TO INSTALL
--------------

  1. On GitHub, open this project, click "Releases" on the right and
     download the .zip file of the newest version.
  2. Close the game.
  3. Unzip the file.
  4. Open your game folder. It is the one with larp.exe in it. VISE has
     already made a folder called "scripts" there.
  5. Copy the "scripts" folder from the zip into the game folder.
     Do not delete the old "scripts" folder: VISE needs what is in it.
     If Windows asks, choose to replace the files.
  6. Start the game and load your save.

These files must be there in the end:

  scripts\interiors.luau

Nothing goes into the "plugins" folder.


HOW TO USE IT
-------------

Open the shared Mods list with F7, or the IVY menu (F6, or RB + D-pad
right) if you have it, and pick Interiors.

  Open All Doors Here     opens every door within the range
  Unlock All Doors Here   unlocks them
  Unlock As I Go          locked doors unlock when you come near
  Lock Them Again         puts back the locks this mod took off
  Door Overlay            a mark on every door: locked, closed, open...
  Interiors on Screen     a mark on every interior found so far
  Range                   how far around you it works

Sealed doors are fixed shut by the game. Nothing can open those.


UPDATE
------

Close the game and copy the new "scripts" folder over the old one.
Your settings stay: they are in scripts\.data in the game folder.


REMOVE
------

Close the game and delete:

  scripts\interiors.luau


YOUR SETTINGS
-------------

They are in scripts\.data\interiors.json in the game folder. The folder
"my-save" in this project has a copy from the day of the backup.


IF SOMETHING DOES NOT WORK
--------------------------

  Nothing happens in the game
    Look for scripts\scripts in your game folder. If it is there, the
    folder was copied one level too deep: move the files up.

  Something else
    Open vise.log in your game folder and search for "interiors".
    The reason is usually there.


CREDITS
-------

VISE, LMB and GTA VI belong to their own makers and are not included.
