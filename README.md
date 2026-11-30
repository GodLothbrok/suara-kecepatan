README-IND
Suara Kecepatan

Aplikasi speedometer berbasis GPS untuk Android 13 ke atas. Kecepatan dibaca dari sensor GPS, ditampilkan di layar, lalu diucapkan lewat Text-to-Speech (TTS) dalam bahasa Indonesia.

Catatan penting:
1. Ini proyek pribadi. Dibuat untuk keperluan dan belajar sendiri, bukan produk komersial, dan tidak ada jaminan atau dukungan resmi.
2. Sebagian besar kode dan konfigurasi dibuat dengan bantuan AI (Claude dari Anthropic). Saya yang menentukan ide, kebutuhan, dan arah proyek, lalu mengujinya sendiri. Kode belum diaudit secara menyeluruh, jadi mungkin masih ada bug atau kekurangan.
3. Gunakan dengan risiko sendiri. Jangan jadikan acuan resmi (misalnya untuk bukti pelanggaran kecepatan), dan jangan mengoperasikan HP saat berkendara.

Fitur:
1. Kecepatan real-time dari GPS dengan tampilan speedometer (km/jam).
2. Narasi suara bahasa Indonesia (id-ID) dengan interval yang bisa dipilih: 5, 10, 15, 30, atau 60 detik.
3. Tetap berjalan saat layar dikunci, memakai layanan latar belakang dengan notifikasi.
4. Tombol Tes suara untuk memeriksa TTS bahasa Indonesia.
5. Saklar untuk menyalakan atau mematikan suara.

Kebutuhan:
1. Android 13 (API 33) atau lebih baru.
2. GPS aktif dan izin lokasi diberikan.
3. Mesin TTS dengan data suara bahasa Indonesia terpasang.

Keterbatasan yang diketahui:
1. Beberapa merek HP (misalnya Xiaomi, Oppo, Vivo, Samsung) membatasi aplikasi di latar belakang. Jika narasi terputus saat layar mati, matikan penghemat baterai untuk aplikasi ini.
2. Kecepatan bisa terbaca 0 sesaat setelah dimulai, sampai GPS mendapat sinyal.
3. Akurasi GPS di dalam ruangan atau area tertutup rendah.
4. Pilihan suara pria atau wanita belum tersedia.

Ucapan terima kasih

Ide awalnya terinspirasi dari proyek Dhi13man/speed_ometer. Kode di repositori ini ditulis ulang dari nol, bukan salinan dari proyek tersebut.

Lisensi

Belum ditentukan. Jika Anda ingin memakai atau memodifikasi kode ini, silakan hubungi pemilik repositori terlebih dahulu.
#########################################################################################################################

README-ENG

Speed ​​Voice

A GPS-based speedometer application for Android 13 and above. It reads speed from the GPS sensor, displays it on the screen, and announces it via Text-to-Speech (TTS) in Indonesian.

Important notes:
1. This is a personal project—created for individual use and learning purposes. It is not a commercial product and comes with no official guarantees or support.
2. Most of the code and configuration were generated with the assistance of AI (Claude by Anthropic). I defined the concept, requirements, and direction of the project, and conducted the testing myself. The code has not been thoroughly audited, so bugs or shortcomings may still exist.
3. Use at your own risk. Do not rely on this for official purposes (such as evidence for speeding violations), and never operate your phone while driving.
   
Features:
1. Real-time speed from GPS, displayed as a speedometer (km/h).
2. Indonesian (id-ID) voice announcements at selectable intervals: 5, 10, 15, 30, or 60 seconds.
3. Continues running while the screen is locked, utilizing a background service with a notification.
4. A "Test Voice" button to verify the Indonesian TTS functionality.
5. A toggle switch to enable or disable voice announcements.
   
Requirements:
Android 13 (API 33) or later.
GPS enabled and location permissions granted.
A TTS engine with Indonesian voice data installed.

Known limitations:
Some smartphone brands (e.g., Xiaomi, Oppo, Vivo, Samsung) impose restrictions on background applications. If voice announcements stop when the screen is off, please disable battery optimization for this app.
The speed may show as 0 immediately after startup until a GPS signal is acquired.
GPS accuracy is low indoors or in enclosed areas.
Options for male or female voices are not yet available.

Acknowledgments
The initial concept was inspired by the project Dhi13man/speed_ometer. The code in this repository has been rewritten from scratch; it is not a copy from that project.

License
Not yet determined. If you wish to use or modify this code, please contact the repository owner first.
