# Disk imajlarını denetleme ve dönüştürme

[Python aracı](../tools/avis_disk.py) yalnız çevrimdışı, ham, normal
dosyalar içindir. Önce imajı kullanan QEMU'yu kapatın. Kaynakla aynı anda
başka bir işlem yazarsa tutarlı bir anlık görüntü garantisi yoktur.
Komutları depo kökünde çalıştırın.

```sh
python3 -B tools/avis_disk.py status build/eski.img
python3 -B tools/avis_disk.py convert build/eski.img build/yeni.img --sectors 16384
python3 -B tools/avis_disk.py status build/yeni.img
```

İlk ve son komut JSON olarak biçimi, nesne sayısını, normal dosya sayısını,
boş kayıt sayısını, verinin gerçek bayt uzunluğunu ve kullanılabilir alanı
gösterir. `used_bytes` ve `free_bytes` toplamı `capacity_bytes` eder.
AD01 ve AD02'de her kayıt kendi 448 veya 4096 baytını ayırır. AD03'te bir
sürümün üstveri hariç 512 baytlık sektörleri sayılır. Son yarım sektör
dolu sayılır. Boş sektörler olsa da 32 nesneden sonra yeni nesne açılamaz.

* `structure-only` AD01 için yapısal denetimdir. Bu biçimde CRC yoktur.
* `ok` en az bir sağlam sürüm olduğunu gösterir. Kullanılmamış ikinci
  yarı `banks` içinde `empty` görünür.
* `recovered` bir yarı bozuk olduğu için diğer sağlam sürüm kullanıldığını
  gösterir. Dönüşüm de bu sürümü alır. Sağlam sürümler arasında en büyük
  sıra numarası, eşitlikte ikinci yarı seçilir.
* Geçersiz imaj, I/O hatası veya var olan hedef çıkış kodu 1 verir.
  CRC kasıtlı değişikliklere karşı kimlik doğrulama sağlamaz.

Kaynak AD01 veya AD02 olduğu gibi kalır. Geri dönmek için bu dosyayı
yeniden seçin. Araç yalnız seçilen sürümde yaşayan kayıtları kopyalar.
Eski boş alan, silinmiş kayıtlar ve geçmiş sürüm taşınmaz. 512 baytlık
579 ile 268435455 sektör arasında bir hedef seçilebilir. Varsayılan
16384 sektördür (8 MiB). Yeni dosyada iki tam kopya bulunur.
Araç hedefle aynı dizinde özel bir geçici dosya hazırlar, diske yazar,
her iki kopyayı tekrar okuyup karşılaştırır ve mevcut adların üzerine
yazmayan bir sabit bağlantı kurar. Son olarak dizini eşzamanlar.
Dosya sisteminin bu işlemleri desteklemesi gerekir. Kesinti, dizinde
`.avis-*` geçici dosyası bırakabilir. Yayımlanmış ad altında yarım imaj
görünmez. Son dizin eşzamanlaması hata verirse hedefi yeniden denetleyin.

[Deneyler](../tests/disk_tools.py) için `make disk-tools-test` çalışır.
Deneyler süreç kesintisini taklit eder. Fiziksel güç kaybı sınanmadı.
[Disk düzeni](ARCHITECTURE.md)
