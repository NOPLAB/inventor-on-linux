# Local installer changes

The vendored upstream baseline is recorded in `UPSTREAM_COMMIT`.

- Capture and validate full Windows installer exit codes for MSI, MSP and EXE
  packages (adapted from Harvi654/Autodesk-Inventor-for-Linux `227e42b`).
- Serialize and atomically replace resume state, and stop on corruption
  (adapted from upstream `f19b3be`).
- Restore the local disabled add-in layout before MSP updates, including
  Japanese resources, without overwriting live files.
