# Getting pictures into an FLI

Tool names only (check each tool's current documentation and version; FLI support per tool is
**unverified** here, nothing in this list was run). Do not copy manuals or art into the repo;
cite by name and link.

## Authoring and converting

| Task | Tools to look at |
|---|---|
| Paint directly in FLI/AFLI | Gunpaint (a C64 FLI painter), FLI Designer, Multipaint (modern, multi-mode: check its mode list for FLI/AFLI/IFLI) |
| Convert a PNG or photo to C64 modes | Pixcen, Multipaint, Retropixels, plus GIMP plug-ins for C64 formats (search for the current one) |
| Koala / Art Studio source art | Koala `.kla` (multicolor, 10003 bytes) and Art Studio `.art`/`.hpi` (hires): not FLI by themselves; a converter or the tools above turn them into FLI by assigning 8 colour sets per cell |

The target after conversion is: **one bitmap (8000 bytes), 8 screen matrices (8 x 1000 bytes), one colour RAM
set (1000 bytes)** for FLI/AFLI; ×2 for IFLI. Put the bitmap and screens in one VIC bank as in
the template (`$4000` bank 1: screens `$4000+n*$400`, bitmap `$6000`).

## Importing into KickAssembler

Formats vary per editor (header bytes, load address, screen order), so **inspect the file first**
(`xxd file | head`, size, load address in the first 2 bytes) and write down the layout before
importing. Then in KickAssembler:

```kickass
* = $6000 "Bitmap"
.import binary "pic.bin", 2 + 8*$400 + 24, 8000   // skip load addr, screens, ... (example offsets; use yours)
```
The `.import binary "file", offset, length` form is documented in the `c64-kickassembler` skill;
its Koala import helper (`LoadPicture`) handles plain Koala only, not FLI.

## Checklist for a new asset

1. Open it in the template: replace the generated `Screen`/`Bitmap` section by `.import binary` lines.
2. Fill colour RAM (`$D800`) from the picture's colour data; the template fills a gradient instead.
3. Look at the left 3 columns; they are the bug area.
4. Build, `shot` on `--ntsc` first, then `--pal`.
