# Survey Kang Heri

Aplikasi Android untuk survei lapangan: marking titik, garis, dan poligon, foto bergeotag, lalu export ke Shapefile (SHP) + foto.

## Unduh APK
Buka halaman **Releases** di repo ini, lalu unduh file `SurveyKangHeri-v1.0.x.apk` terbaru.

## Fitur
- Basemap online (OpenStreetMap, citra satelit Esri, topografi) dengan cache otomatis untuk dipakai offline
- Peta offline dari file MBTiles raster (dibuat di QGIS)
- Titik dari posisi GPS, tengah peta, atau tap langsung di peta
- Garis & poligon: tap vertex, tambah dari GPS, atau rekam jejak GPS otomatis
- Edit vertex (pindah, sisip, hapus) dan undo
- Foto bergeotag (koordinat GPS, waktu, dan ID ditulis ke EXIF)
- Foto saat merekam garis/poligon otomatis menjadi titik dengan kolom `id_garis`
- Export ZIP: `titik.shp`, `garis.shp`, `poligon.shp`, folder `foto/`, `foto.csv`, `survey.kml`
- Sistem koordinat export: WGS 84 (EPSG:4326) atau UTM zona otomatis

## Build
APK dibuat otomatis oleh GitHub Actions setiap ada perubahan di branch `main`.
