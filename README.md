# Azeroth HD Map

A World of Warcraft: Forever add-on that replaces the world map with high-resolution art:
HD (the game's own maps, AI-upscaled to 4x detail) or Fantasy (every zone redrawn as a
hand-painted map). Also adds map zoom, fog of war that follows your exploration, an
"Explored x/y" counter and a zone-completed announcement.

Players: install it from CurseForge:
<https://www.curseforge.com/wow/addons/azeroth-hd-map-core>

This repository is the core add-on (code only). The map art comes in separate style packs
(`AzerothHDMap_HD`, `AzerothHDMap_Fantasy`), which are not in this repository.

## How it works
- `Core.lua` hooks `C_Map.GetMapArtLayerTextures`: for a map that has a style pack, the game
  gets the pack's tiles instead of its own. Explored areas and fog are redrawn on top.
- A style pack is its own add-on (`## Dependencies: AzerothHDMap`) that registers itself:

  ```lua
  AHD_MANIFEST = AHD_MANIFEST or {}
  AHD_EXT = AHD_EXT or {}
  AHD_PACK_ROOT = AHD_PACK_ROOT or {}
  AHD_MANIFEST["mystyle"] = { [1429] = { [1] = 12 }, ... }   -- uiMapID (or zone slug) -> layer -> tile count
  AHD_EXT["mystyle"] = "blp"
  AHD_PACK_ROOT["mystyle"] = "Interface\\AddOns\\MyPack\\Packs\\"
  ```

  Tiles are `Packs\<style>\<key>_<layer>_<n>.blp`. A pack is only used for a map when its
  tile count matches the game's (`/ahd info` shows it).
- Language packs: place names are drawn into the map art, so a pack can provide a style in
  another language. It registers like any style pack, plus:

  ```lua
  AHD_LANG = AHD_LANG or {}
  AHD_LANG["HD_FR"] = { base = "hd", locale = "frFR", label = "Français" }
  ```

  It is then not listed as a style: it draws its base style when the map language
  (`/ahd` > Map language, or `/ahd lang`; "Auto" = the client's language) is that locale,
  and the base style fills in zones it doesn't cover.
- Unexplored art: a pack can also ship each map as it looks before anything is discovered
  (`<key>_<layer>_u<n>.blp`) and set `AHD_UNEXPLORED["mystyle"] = true`. The hidden fog then
  shows that art in HD instead of the game's own low-resolution tiles.
- `tools/` has the Python scripts that build packs from map images
  (`upscale_tiles.py`, `build_all.py`; needs Pillow, numpy and etcpak, and Real-ESRGAN for
  AI upscaling).

## In game
`/ahd` opens the settings. `/ahd info [mapID]`, `/ahd lang auto | enUS | frFR`, `/ahd fog on | off | hidden | grey | tint`, `/ahd minimap`,
`/ahd changelog`, `/ahd report`.

## Contributing
Issues and pull requests are welcome. If you make a style pack or a language pack, it
works best as its own add-on that registers with the globals above.

## License
Code: MIT (see `LICENSE`). Map images, the "Azeroth HD Map" name and the logo are not covered
by it. Not affiliated with or endorsed by Blizzard Entertainment.
