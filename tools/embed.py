from pathlib import Path
import sys
source, target = map(Path, sys.argv[1:])
data = source.read_bytes()
assert data.startswith(b'\xef\xbb\xbf'), 'PowerShell 5.1 requires UTF-8 BOM'
target.parent.mkdir(parents=True, exist_ok=True)
with target.open('w', encoding='ascii', newline='\n') as f:
    f.write('static const unsigned char payload[] = {\n')
    for i in range(0,len(data),16):
        f.write('    '+','.join('0x%02x'%x for x in data[i:i+16])+',\n')
    f.write('};\n')
