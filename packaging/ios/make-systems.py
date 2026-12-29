#!/usr/bin/env python3
"""Make packaging/ios/es_systems.cfg: the Linux build's systems that an iPhone can play.

Usage: make-systems.py <Linux es_systems.cfg> <RetroArch's pkg/apple/update-cores.sh> <output>
(the first one is usr/share/emulationstation/es_systems.cfg inside AcroBato's AppImage)

Kept: systems with a RetroArch core on RetroArch's iOS list, plus PPSSPP. Core names become the iOS
ones, because AcroBatoIOS.mm builds the launch link from them.
"""
import copy
import re
import sys
import xml.etree.ElementTree as ET

linux, cores_sh, out = sys.argv[1:4]
block = re.search(r'appstore_cores=\((.*?)\n\)', open(cores_sh).read(), re.S).group(1)
IOS = {x for x in (line.strip() for line in block.splitlines()) if x and not x.startswith('#')}
# Batocera's core name -> RetroArch's file name, or the nearest core iOS has
NAMES = {
    'genesisplusgx': 'genesis_plus_gx', 'mupen64plus-next': 'mupen64plus_next', 'parallel_n64': 'mupen64plus_next',
    'pce_fast': 'mednafen_pce_fast', 'pcfx': 'mednafen_pcfx', 'vb': 'mednafen_vb', 'beetle-saturn': 'mednafen_saturn',
    'melonds': 'melondsds', 'hatari': 'hatarib', 'mednafen_lynx': 'handy', 'arduous': 'ardens',
    'swanstation': 'mednafen_psx_hw', 'blastem': 'genesis_plus_gx', 'yabasanshiro': 'yabause', 'fmsx': 'bluemsx',
}
assert not (missing := set(NAMES.values()) - IOS), f'not on the iOS list any more: {missing}'

root = ET.parse(linux).getroot()
skipped = []
for system in list(root):
    old = system.find('emulators')
    new = ET.Element('emulators')
    found, default = [], None
    for emulator in old if old is not None else []:
        if emulator.get('name') == 'ppsspp':
            e = ET.SubElement(new, 'emulator', name='ppsspp')
            ET.SubElement(ET.SubElement(e, 'cores'), 'core', default='true').text = 'ppsspp'
        if emulator.get('name') != 'libretro':
            continue
        for core in emulator.iter('core'):
            name = NAMES.get(core.text, core.text)
            if name in IOS and name not in found:
                found.append(name)
                if core.get('default') == 'true':
                    default = name
    if found:
        e = ET.Element('emulator', name='libretro')
        cores = ET.SubElement(e, 'cores')
        for name in found:
            c = ET.SubElement(cores, 'core')
            c.text = name
            # one default per system; PPSSPP's own app comes first for PSP
            if name == (default or found[0]) and not len(new):
                c.set('default', 'true')
        new.append(e)
    if not len(new):
        skipped.append(system.findtext('name'))
        root.remove(system)
        continue
    system.remove(old)
    system.append(new)
    system.find('command').text = 'acrobato-ios %ROM%'  # not run; see FileData::launchGame on iOS
    # RetroArch on iOS can't open these Linux disk images
    ext = system.find('extension')
    ext.text = ' '.join(x for x in ext.text.split() if x.lower() not in ('.squashfs',))
ET.indent(root)
ET.ElementTree(root).write(out, encoding='utf-8', xml_declaration=True)
print(f'{len(root)} systems kept, {len(skipped)} left out: {" ".join(skipped)}')
