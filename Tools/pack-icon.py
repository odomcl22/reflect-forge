"""Store the app's generated PNG renditions in the macOS .icns container."""
from pathlib import Path
from struct import pack
def chunk(name,data):
    return pack(">4sI",name.encode(),len(data)+8)+data
blocks=[]
for code,size,suffix in [('icp4',16,''),('ic11',16,'@2x'),('icp5',32,''),('ic12',32,'@2x'),('ic07',128,''),('ic13',128,'@2x'),('ic08',256,''),('ic14',256,'@2x'),('ic09',512,''),('ic10',512,'@2x')]:
    blocks.append(chunk(code,Path(f'build/Reflect.iconset/icon_{size}x{size}{suffix}.png').read_bytes()))
Path('Reflect.icns').write_bytes(chunk('icns',b''.join(blocks)))
