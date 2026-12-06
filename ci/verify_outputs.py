"""Memeriksa hasil uji: SHP terbaca, EXIF GPS benar, ZIP valid, UTM cocok dengan pyproj."""
import glob, io, os, sys, zipfile
import shapefile
from PIL import Image
from PIL.ExifTags import GPSTAGS
from pyproj import Transformer

out = 'build/test_out'
ok = True
def check(cond, msg):
    global ok
    print(('OK   ' if cond else 'GAGAL') + ' ' + msg)
    ok = ok and cond

# UTM
vals = [list(map(float, l.split())) for l in open(f'{out}/utm.txt')]
for (lat, lon, epsg), (x, y) in zip([(-6.175392, 106.827153, 32748), (3.5952, 98.6722, 32647)], vals):
    tx, ty = Transformer.from_crs(4326, epsg, always_xy=True).transform(lon, lat)
    check(abs(tx - x) < 0.01 and abs(ty - y) < 0.01, f'UTM EPSG:{epsg} app=({x:.3f},{y:.3f}) pyproj=({tx:.3f},{ty:.3f})')

# EXIF
im = Image.open(f'{out}/geotag.jpg'); im.load()
ex = im.getexif()
check(ex.get(0x0112) == 6, f'Orientation dipertahankan = {ex.get(0x0112)}')
check(ex.get(0x010E) == 'HERI-P001', f'ImageDescription = {ex.get(0x010E)}')
gps = {GPSTAGS.get(k, k): v for k, v in ex.get_ifd(0x8825).items()}
def dms(v, ref):
    d = float(v[0]) + float(v[1]) / 60 + float(v[2]) / 3600
    return -d if ref in ('S', 'W') else d
lat = dms(gps['GPSLatitude'], gps['GPSLatitudeRef']); lon = dms(gps['GPSLongitude'], gps['GPSLongitudeRef'])
check(abs(lat + 7.801234) < 1e-6 and abs(lon - 110.364567) < 1e-6, f'GPS EXIF = {lat:.7f}, {lon:.7f}')
check(abs(float(gps['GPSAltitude']) - 112.5) < 0.01, f'Altitude = {gps["GPSAltitude"]}')
exif_ifd = ex.get_ifd(0x8769)
check(exif_ifd.get(0x9003) == '2026:12:06 21:35:07', f'DateTimeOriginal = {exif_ifd.get(0x9003)}')
check(im.size == (64, 48), f'Gambar masih bisa dibaca, ukuran {im.size}')

# ZIP + SHP
for kind in ['wgs', 'utm']:
    z = glob.glob(f'{out}/{kind}/*.zip')[0]
    zf = zipfile.ZipFile(z)
    check(zf.testzip() is None, f'[{kind}] ZIP valid: {os.path.basename(z)}')
    names = zf.namelist()
    print('      isi:', ', '.join(n.split('/', 1)[1] for n in names))
    root = names[0].split('/')[0]
    def rd(base):
        return shapefile.Reader(shp=io.BytesIO(zf.read(f'{root}/{base}.shp')),
                                shx=io.BytesIO(zf.read(f'{root}/{base}.shx')),
                                dbf=io.BytesIO(zf.read(f'{root}/{base}.dbf')), encoding='utf-8')
    t = rd('titik'); recs = t.records()
    check(len(t) == 2 and t.shapeType == 1, f'[{kind}] titik: {len(t)} fitur, tipe {t.shapeType}')
    r0 = recs[0].as_dict()
    print('      atribut titik 1:', r0)
    check(r0['keterangan'] == 'Sumur warga, kondisi baik – ä', f'[{kind}] teks UTF-8 utuh')
    check(r0['foto'] == 'foto/HERI-P001_1.jpg', f'[{kind}] kolom foto')
    check(recs[1].as_dict()['id_garis'] == 'HERI-L001', f'[{kind}] kolom id_garis')
    g = rd('garis'); check(len(g) == 1 and g.shapeType == 3, f'[{kind}] garis OK, panjang_m={g.record(0)["panjang_m"]}')
    a = rd('poligon'); pts = a.shape(0).points
    area2 = sum(pts[i][0]*pts[i+1][1]-pts[i+1][0]*pts[i][1] for i in range(len(pts)-1))
    check(a.shapeType == 5 and area2 < 0 and pts[0] == pts[-1], f'[{kind}] poligon searah jarum jam & tertutup, luas_m2={a.record(0)["luas_m2"]}')
    prj = zf.read(f'{root}/poligon.prj').decode()
    check(('UTM_Zone_49S' in prj) if kind == 'utm' else prj.startswith('GEOGCS'), f'[{kind}] PRJ: {prj[:40]}...')
    if kind == 'utm':
        x, y = t.shape(0).points[0]
        tx, ty = Transformer.from_crs(4326, 32749, always_xy=True).transform(110.364567, -7.801234)
        check(abs(x - tx) < 0.01 and abs(y - ty) < 0.01, f'[utm] koordinat titik cocok pyproj ({x:.2f},{y:.2f})')
    fz = zf.read(f'{root}/foto/HERI-P001_1.jpg')
    check(Image.open(io.BytesIO(fz)).getexif().get(0x010E) == 'HERI-P001', f'[{kind}] foto di ZIP bergeotag')

print('\nSEMUA PEMERIKSAAN LULUS' if ok else '\nADA PEMERIKSAAN GAGAL')
sys.exit(0 if ok else 1)
