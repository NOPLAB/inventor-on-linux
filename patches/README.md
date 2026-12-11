# Wine compatibility patches

Patch filenames use the component name followed by a description of the change.
The build definitions select and apply them to Wine Staging 11.8.

The ntdll-actctx, rpcrt4-ndrstubcall3 and combase-stub-activation-context patches are copied without changes from:
https://github.com/Harvi654/Autodesk-Inventor-for-Linux
commit 7d4c1e4a460400798159ef8a27e2b00dece3d61f.

They modify Wine and are licensed LGPL-2.1-or-later (COPYING.LIB).
See upstream docs/arch-hyprland.md for observations and reproduction details.
The following LGPL-2.1-or-later patches are backported from
[Harvi654/winum at `944ba52`](https://github.com/Harvi654/winum/tree/944ba52a9274f481e8915d6feaf20f299e602c49/patches),
including their Wine regression tests:

- `comctl32-statusbar-erase-background.patch` (v2): only themed v6 leaves
  backgrounds to `WM_ERASEBKGND`; unthemed v6 and v5 repaint in `WM_PAINT`.
  `SB_SETTEXT` requests erasure for both themed and unthemed v6.
- `oleaut32-typedesc-pointee.patch` (v3): stores encoded array pointees in
  the owning descriptor table rather than allocating them separately.
- `oleaut32-typedesc-z-offsets.patch`: apply after `pointee` to reconstruct
  full 32-bit offsets; the winum version adds boundary coverage.

The locally authored `wintrust-bypass-verification.patch` and
`msxml3-nodemap-return-inserted.patch` also modify Wine and are distributed under
LGPL-2.1-or-later. The MSXML patch is local (not from winum) and valid for
both `git apply` and GNU `patch`. The project root's MIT license does not
apply to the Wine patches.

All patches are applied against Wine Staging 11.8 by the Nix derivations in
`flake.nix`. The locked Nixpkgs source supplies the original Wine sources, staging
patch set and source hashes. No Autodesk source code is included.
