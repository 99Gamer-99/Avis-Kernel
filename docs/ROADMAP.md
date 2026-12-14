# Avis Çekirdeği Yol Haritası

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
| **0 · Mevcut temel** | QEMU'da 64 bit açılış, Goose derleme hattı, sabit bellek havuzu, görev sırası ve ELF/PE başlık kontrolü. | `make test` geçer. QEMU, `AVIS` imzasını görür. Uygulama yükleme henüz plan aşamasındadır. |
| **1 · Görev ve bellek** | Seri çıktı, iki çekirdek görevi arasında isteğe bağlı geçiş, ardından zamanlayıcı kesmesiyle geçiş. Fiziksel bellek sayfalarını ayırma ve geri verme, süreçlere ayrı adres alanları oluşturma. | QEMU'da iki görev kendi sayaç ve yığınlarını korur. Bir süreç hatalı bellek erişimi yaptığında çekirdek ve diğer süreç çalışmaya devam eder. |
| **2 · İlk Linux uygulaması** | 64 bit statik ELF yükleyici, kullanıcı modunda çalıştırma, Linux x86-64 sistem çağrısı kurallarına göre başlangıçta `write` ve `exit`. | Linux için derlenmiş aynı ikili, Avis'te beklenen metni ve çıkış kodunu üretir. |
| **3 · Geniş Linux uyumu** | Dinamik yükleyiciyi (`PT_INTERP`) ve paylaşılan kütüphaneleri devreye al. Dosya ve süreç işlemleri, bellek eşleme, sinyaller, iş parçacıkları, ağ ve grafik uygulamalarının ihtiyaçlarını testlere göre genişlet. | Önce bir dağıtımdan alınmış dinamik konsol programı çalışır. Sonra standart konsol, ağ ve masaüstü uygulamaları, her birine ait gerçek görevlerle denenir. |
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

Geçiş ölçütü, A’nın korumalı koda yazma hatasından sonra B’nin özel sayacını
1’den 2’ye yükseltmesi, çıkması ve çekirdeğin sayfaları geri alıp `AVIS`
imzasına ulaşmasıdır. Bu sonuç yerleşik test koduyla gözlendi.

Bağımsız kabulden sonraki ilk iş Linux için derlenmiş **aynı statik x86-64
ELF** dosyasını Linux ve Avis üzerinde çalıştırmaktır. `write` ile üretilen
baytlar ve `exit` kodu eşleşmelidir. Kullanıcı uygulaması aşamasında kayan
nokta ve SIMD durumunun saklanması ayrıca doğrulanacak. Dinamik ELF,
AppImage, Windows, çok çekirdek ve gerçek donanım daha sonraki aşamalardadır.
