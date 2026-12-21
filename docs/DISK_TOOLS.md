# Disk imajlarını denetleme ve dönüştürme

[Python aracı](../tools/avis_disk.py) yalnız çevrimdışı, ham, normal
dosyalar içindir. Önce imajı kullanan QEMU'yu kapatın. Kaynakla aynı anda
başka bir işlem yazarsa tutarlı bir anlık görüntü garantisi yoktur.
Komutları depo kökünde çalıştırın.

## Sistem imajını kurtarma

16 MiB boyutundaki [Avis sistem imajında](CONSOLE.md#kalıcı-oturum) ilk
1 MiB'da açılış kodu bulunur. Bu nedenle ham AD03 komutlarını doğrudan bu
dosya üzerinde çalıştırmayın. QEMU'yu kapatın. Çalışma dosyasını saklayın
ve çıktı için henüz var olmayan bir ad kullanın.

```sh
AVIS_FROM=avis-calisma.img AVIS_TO=avis-kurtarilan.img make system-recover
```

[Goose aracı](../tools/rescue.goose) iki kopyanın boyutunu, üstveri ve dosya
sağlama toplamlarını, adları, izinleri, üst dizinleri ve veri sınırlarını
denetler. Geçerli kopyalardan en yenisini seçer. Yeni derlemenin açılış
bölümünü kullanır ve seçilen veriyi iki kopyaya da yazar. Dosyayı yeniden
okuyup karşılaştırır. Mevcut bir hedefin üzerine yazmaz. İki kopya da
bozuksa veya aynı sürümdeki iki geçerli kopyanın içerikleri farklıysa
çıktı oluşturmaz. Kaynak ve hedef sıradan dosyalar olmalıdır.

Son yazma bozuksa önceki sürümdeki dosyalar geri gelebilir. Programlar
kaynakta kayıtlı izinleriyle korunur. Sağlama toplamı kaynağın güvenilir
olduğunu kanıtlamaz. Açılış denemesini yalnız kendi QEMU imajınızda yapın.

## Dosya aktarımı

QEMU kapalıyken kendi 16 MiB sistem imajınızdan bir dosya alabilir veya
yeni bir imaj kopyasına dosya ekleyebilirsiniz. İşlemler [Goose aracıyla](../tools/rescue.goose)
yapılır. Kaynak imaja yazılmaz. Her seferinde henüz var olmayan bir hedef seçin.
İmajı veya çalışma klasörünü işlem sırasında başka bir program değiştirmemelidir.

Aşağıdaki örnek sistem imajına aynı derlemedeki küçük bir ELF dosyasını
ekler. Ardından programı geri alıp iki dosyayı bayt bayt karşılaştırır.

```sh
make system-image &&
AVIS_FROM=build/avis-system.img AVIS_FILE=build/hello-static \
  AVIS_PATH=/ornek AVIS_TO=yeni.img make system-put &&
AVIS_FROM=yeni.img AVIS_PATH=/ornek AVIS_TO=ornek.elf make system-get &&
cmp build/hello-static ornek.elf
```

[Konsol açılışındaki](CONSOLE.md#kalıcı-oturum) QEMU komutunda
`file=avis-calisma.img` yerine `file=yeni.img` kullanın. Yeni dosya yalnız
sahibinin okuyup yazabildiği `600` izniyle eklenir. Güvendiğiniz bu örneğe
`chmod 700 /ornek` ile çalıştırma izni verin. `run /ornek 42` komutu
`Merhaba` yazıp 42 döndürür. Aktarım, programın uyumlu olduğunu göstermez.

- `AVIS_FROM` kaynak imajdır. `AVIS_TO` eklemede yeni imaj, geri almada
  yeni bir normal dosyadır. `AVIS_FILE` yalnız eklemede kullanılır.
  Mevcut hedefler, aygıt dosyaları ve son bileşeni simgesel bağlantı olan
  kaynaklar reddedilir. Hedef klasör sabit bağlantıyı desteklemelidir.
- `AVIS_PATH` imajdaki tam dosya yoludur. En fazla 127 bayt ve her ad
  en fazla 48 bayttır. Adlarda ASCII harf, rakam, nokta, alt çizgi ve
  kısa çizgi kullanılabilir. Boş adlar, `.`, `..` ve simgesel bağlantılar
  izlenmez. Üst dizin önceden oluşturulmuş olmalıdır. Kayıt sınırı 32'dir.
- Okuma, kurtarmadaki gibi en yeni sağlam kopyadan yapılır. Aktarma
  imajın sahibine bütün normal dosyaları okuma imkânı verir. Konuk
  işletim sisteminde oturum açılmaz. Yeni imaja yerel derlemenin açılış
  bölümü ve güncellenmiş verinin iki kopyası yazılır. Eski imajı saklayın.

## Ham AD01, AD02 ve AD03 dosyaları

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
  sıra numarası seçilir.
* Sürüm numaraları eşitse iki sağlam kopyanın içeriği karşılaştırılır.
  AD02'de tüm sektörler, AD03'te üstveri ve dosyaların dolgu dahil kapladığı
  sektörler eşleşmelidir. Çelişkide araç hata verir ve çıktı imajı oluşturmaz.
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
