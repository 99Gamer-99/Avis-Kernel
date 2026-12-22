# Avis Çekirdeği Yol Haritası

Avis x86-64 QEMU’da `hello-static` ve statik glibc ile bağlanan
`hello-libc` örneklerini çalıştırır. Aşama 3’e giriş yalnız bu ikinci örneği kapsar.
Windows hedefi seçili programlar, tüm Windows değil.

Avis, x86-64 üzerinde çalışan bağımsız bir işletim sistemi çekirdeğidir. Hedef,
mevcut Linux uygulamalarını değiştirmeden geniş ölçekte çalıştırmak, AppImage
paketlerini açıp çalıştırmak ve Windows `.exe` uygulamalarını bir uyumluluk
katmanıyla başlatmaktır. Ranix, uygulama uyumluluğu ve performans için karşılaştırma
noktasıdır. [Ranix proje sitesi](https://ranix.org/)

## Assembly ve Goose iş bölümü

- **Assembly** açılışı, işlemci modu geçişlerini, yazmaç ve yığın değişimini,
  kesme giriş ve dönüşünü, uygulama ile çekirdek arasındaki sistem çağrısı
  geçişini üstlenir. Bu kod `arch/x86_64/` altında kalır.
  [Intel sistem programlama kılavuzu](https://www.intel.com/content/www/us/en/developer/articles/technical/intel-sdm.html)
- **Goose** bellek ayırma kurallarını, görev seçimini, süreç ve dosya yönetimini,
  yükleyicileri ve uyumluluk işlevlerini geliştirmenin ana dilidir. Derleyici
  tarafında mevcut Goose → C → x86-64 akışıyla başlanır. Derleme ve teşhis
  araçlarında Goose kullanılır. Assembly ile Goose arasındaki çağrı kuralları,
  korunacak yazmaçlar ve yığın hizası belgelenir ve test edilir.

## Uygulama sırası ve kabul ölçütleri

| Aşama | Yapılacak iş | Geçiş ölçütü |
| --- | --- | --- |
| **0 · Mevcut temel** | QEMU'da 64 bit açılış, Goose derleme hattı, sabit bellek havuzu, görev sırası ve ELF/PE başlık kontrolü. | `make test` geçer. QEMU, `AVIS` imzasını görür. |
| **1 · Görev ve bellek** | Seri çıktı, iki çekirdek görevi arasında isteğe bağlı geçiş, ardından zamanlayıcı kesmesiyle geçiş. Fiziksel bellek sayfalarını ayırma ve geri verme, süreçlere ayrı adres alanları oluşturma. | QEMU'da iki görev kendi sayaç ve yığınlarını korur. Bir süreç hatalı bellek erişimi yaptığında çekirdek ve diğer süreç çalışmaya devam eder. |
| **2 · İlk Linux uygulaması** | 64 bit statik ELF yükleyici, kullanıcı modunda çalıştırma, Linux x86-64 sistem çağrısı kurallarına göre başlangıçta `write` ve `exit`. | Linux için derlenmiş aynı ikili, Avis'te beklenen metni ve çıkış kodunu üretir. |
| **3 · Geniş Linux uyumu** | Statik glibc başlangıcından sonra dinamik yükleyiciyi (`PT_INTERP`) ve paylaşılan kütüphaneleri devreye al. Dosya ve süreç işlemleri, bellek eşleme, sinyaller, iş parçacıkları, ağ ve grafik uygulamalarının ihtiyaçlarını testlere göre genişlet. | Önce bir dağıtımdan alınmış dinamik konsol programı çalışır. Sonra standart konsol, ağ ve masaüstü uygulamaları, her birine ait gerçek görevlerle denenir. |
| **4 · AppImage** | Kullanıcı alanında ilk x86-64 Type 2 paketi SquashFS arşivinden çıkar, `AppRun` ile başlat. Sonra standart çalıştırıcının kullandığı FUSE yolunu ekle. | Önce örnek paketin içindeki uygulama beklenen işi yapar. Ardından değiştirilmemiş Type 2 AppImage doğrudan çağrıldığında çalışır ve kapanır. |
| **5 · Windows `.exe`** | 64 bit PE32+ konsol örneğiyle başla. Yükleyici, bölümleri belleğe eşler ve gerekirse adresleri düzeltir. Kullanıcı alanındaki Windows uyumluluk katmanı, programın çağırdığı Windows işlevlerini sağlar. Daha geniş uygulama desteği için Wine taşımasını değerlendir. | Değiştirilmemiş bir Windows konsol `.exe` dosyası, içe aktardığı işlevlerle çıktı verir ve beklenen kodla kapanır. Kapsam uygulama çalıştırmadır. |
| **6 · Ölçek ve gerçek donanım** | Çok çekirdek desteği, daha geniş donanım denemesi ve ölçümlerin gösterdiği darboğazları iyileştirme. | Desteklenen bir x86-64 makinede temel senaryolar geçer. Uygulama uyumu ve performans sonuçları ölçüm koşullarıyla yayımlanır. |

AppImage ve `.exe` iki ayrı iş olarak ilerleyebilir. AppImage için Linux uygulama
katmanı temel bağımlılıktır. İlk PE örneği kullanıcı modu, bellek ve dosya
altyapısı hazır olunca başlayabilir. İlk hedefler x86-64'tür. Grafik uygulamalar
için gereken servisler uyumluluk aşamasında, Avis'in kendi masaüstü arayüzü ve
kapsamlı güvenlik denetimi daha sonra ele alınır.

İlk `.exe` denemesi bağımsız bir konsol programını yükleyip başlatır. Kurulum
sihirbazı kullanan uygulamalar, ihtiyaç duydukları Windows işlevleri geldikçe
ayrıca sınanır. AppImage için paket açma, uygulamayı başlatma ve geçici dosyaları
kapanışta temizleme birlikte sınanır.

[Linux program başlatma](https://man7.org/linux/man-pages/man2/execve.2.html) ·
[Linux dinamik yükleyicisi](https://man7.org/linux/man-pages/man8/ld.so.8.html) ·
[AppImage mimarisi](https://docs.appimage.org/reference/architecture.html) ·
[AppImage çıkarıp çalıştırma](https://docs.appimage.org/user-guide/troubleshooting/fuse.html) ·
[Microsoft PE biçimi](https://learn.microsoft.com/en-us/windows/win32/debug/pe-format) ·
[Wine uyumluluk yaklaşımı](https://www.winehq.org/about)

## Uyumluluk ve hız nasıl ölçülecek?

- **Uyumluluk.** Sürümü sabitlenmiş bir x86-64 Linux uygulama listesi oluştur.
  Konsol araçları, ağ uygulamaları ve masaüstü uygulamaları için beklenen işi
  tanımla. Her uygulamada açılışı, yapılan işi, çıktıyı ve kapanışı doğrula.
  Başarısız ve henüz çalıştırılamayan örnekleri de toplamda göster. Başlangıç
  önerisi, her grupta en az %95 başarıyı uzun vadeli sürüm hedefi olarak izlemek.
  Uygulama testlerini ilgili Linux Test Project (LTP) testleriyle tamamla.
  [Linux Test Project](https://linux-test-project.readthedocs.io/en/latest/)
- **Performans.** Avis, Ranix ve Linux'ta aynı ikiliyi aynı girdi, donanım veya
  sanal makine ayarlarıyla ölç. Uygulamanın başlaması ve işi tamamlaması için geçen
  süre ile tepe RAM kullanımını kaydet. Soğuk ve sıcak çalıştırmaları ayrı ölç.
  Tekrar sayısını, ortanca sonucu ve yavaş çalıştırmaları gösteren 95. yüzdelik
  dilimi raporla. Hız hedefini ortak iş yüklerinde, sonuç doğruluğu ve uyumluluk
  korunarak testi tekrarladığında görülen farkla değerlendir.

## Aşama 1’den Aşama 2’ye

İlk yarıda seri çıktı, iki Goose görevinde gönüllü geçiş, yığın korumaları
ve çağrı sözleşmeleri sınandı. İkinci yarıda tek işlemcili QEMU’da kesme
dönüşü, kesmeyle zorunlu geçiş, etkin Goose çağrısında erteleme, fiziksel
sayfa ayırma ve iki yerleşik Ring 3 görevinde yalıtım testleri geçti.
[Kanıtlar ve bozma deneyleri](TESTING.md) aynı test zincirinde yer alır.

Aşama 1 güvenlik kapısında sekiz kullanıcı ihlalinin her birinde yalnız A
durmalı, B kendi sayacını 1’den 2’ye taşıyıp çıkmalı, çekirdek 14 çerçeveyi
temizleyip geri almalıdır. Çekirdek hataları ise kontrollü durmalıdır.
[Tehdit modeli](THREAT_MODEL.md) ve [51 madde](SECURITY.md) hangi sonucun
hangi aşama için geçerli olduğunu gösterir.

## Aşama 2 · İlk çalışan program

[hello-static v1](COMPATIBILITY.md) tek süreçte statik x86-64 ELF64 olarak
çalıştı. `make app-test` aynı dosyanın Linux ve Avis çıktısını ve 0/42 çıkış
kodlarını karşılaştırır. Yükleme, `write`, `exit`, iki kez çalıştırma, hata
yalıtımı ve iade bu dar kapsamda sınanır.

## Aşama 3’e giriş

[hello-libc v1](COMPATIBILITY.md) ile statik glibc başlangıcı, TLS, heap,
RELRO ve SSE2 durumunun korunması sınandı. `make app-test` aynı ikilinin
Linux ve Avis’te satır sonu dahil sekiz baytlık çıktısını ve 0/42 çıkışlarını
doğrular. Geniş Linux uyumu hâlâ açık. Dosya erişimi, `PT_INTERP` ve `mmap`
için ölçülen sınırlar [paket durumunda](IMPLEMENTATION_STATUS.md) kayıtlıdır.
AppImage, Windows, çok çekirdek ve gerçek donanım ayrı aşamalardadır.

## Sekiz paketin aşamalarla ilişkisi

Aşama numaralarıyla iş paketi numaraları farklıdır. [Durum defteri](IMPLEMENTATION_STATUS.md)
her paket için ölçülen sonucu verir.

| Aşama | Katkı | Kalan |
| --- | --- | --- |
| 3 · Geniş Linux uyumu | Paket 1–6. Dosya okuma, 16 MiB özel eşleme, diskten statik execve, iki eşzamanlı istek ve dinamik fork/execve | Profillerin birlikte çalışması, genel TCP ve dağıtım programları |
| 4 · AppImage | Paket 8. Kullanıcı alanında kendi Type 2 örneklerimiz, zlib ve XZ | Genel SquashFS, FUSE ve üçüncü taraf programları |
| 5 · Seçili Windows programları | [Sabit tabanlı PE32+](CONSOLE.md) ve üç KERNEL32 işleviyle bir konsol örneği | Başka DLL'ler, adres düzeltmeleri ve bağımsız Windows programları |
| 6 · Ölçek ve gerçek donanım | Paket 7. QEMU'da VGA, PS/2, IDE ve BIOS ISO. [İki işlemcide eşzamanlı kullanıcı kodu](../tests/cpu_work.py) ve [iş parçacığı zamanlaması](../tests/multi_lane.py) | Gerçek aygıtlar, ikiden çok işlemci, DMA/IOMMU ve imzalı açılış |

Bu katkılar ilgili aşamanın tamamlandığını göstermez.

## Bekleyen güvenlik işleri

[Durum tablosu](SECURITY.md) ile [test rehberi](TESTING.md) bir ve iki
sanal işlemcili QEMU profillerini kapsar. Kimlik, dosya izinleri, yol sınırları, salt
okunur ortam ve kaynak kotaları için kabul ve ret deneyleri vardır.
SMEP ve SMAP açılışta zorunludur. Çekirdek adresini değiştiren imaj
`build/avis-aslr` dosyasıdır. Bu deneyler genel Linux uyumu veya
fiziksel aygıt desteği anlamına gelmez.

| Aşama | Sınanacak koruma ve kabul ölçütü |
| --- | --- |
| 2–3 | Yeni programlar eklenince kullanıcı tamponlarını, süreç kaynaklarını, sayfa ve süre sınırlarını yeniden doğrula. |
| 3 | En az yetki, genel hesap yönetimi, eşzamanlı erişim, ağ paketleri ve erişim kuralları. Yeni profillerde dosya ve bağlantı izinlerini, güvenilmeyen ortamları, adres çeşitliliğini ve işlemci korumalarını yeniden doğrula. Her izin için reddetme yolu sınanmalı. |
| 4 | AppImage ve SquashFS girdisi geçici dizinden çıkamamalı. İzinler ve kapanış temizliği bozuk paketlerde de denetlenmeli. |
| 5 | PE bölüm sınırları, içe aktarmalar ve dar Win32 izinleri. Kapsam dışındaki çağrılar kontrollü reddedilmeli. |
| 6 | Sürücü ve DMA sınırları, IOMMU, imzalı açılış ve güncelleme, modül yükleme, güvenilir rastgelelik, denetim günlüğü ve yan kanal riskleri gerçek platformda değerlendirilmeli. |

## Genişletme sırası

[Durum çizelgesi](IMPLEMENTATION_STATUS.md) paket 1–6'yı Aşama 3,
paket 7'yi Aşama 6'nın QEMU bölümü ve paket 8'i Aşama 4'ün ilk
basamağı olarak izler. Gerçek donanım doğrulaması ayrıdır.
