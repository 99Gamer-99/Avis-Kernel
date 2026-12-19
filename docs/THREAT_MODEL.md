# Avis tehdit modeli

Avis tek işlemcili x86-64 QEMU’da `hello-static` ve statik glibc ile bağlanan
`hello-libc` örneklerini çalıştırır. Aşama 3’e giriş yalnız bu ikinci örneği kapsar.
Windows hedefi seçili programlar, tüm Windows değil.
Model, iki yerleşik görev ile dışarıdan Multiboot modülü olarak verilen
statik ELF64 ve sınırlı PIE programlarının Ring 3 sınırını kapsar. Açılış yükleyicisine
ve komut satırını seçen testçiye güvenilir. Modülün içeriği, sistem çağrısı
numarası, adresler ve uzunluklar güvenilmez girdilerdir. Aynı anda bir işlemci bir kullanıcı bağlamını yürütür. Her bağlam
yalnız kendi okunabilir baytlarını COM1’e gönderebilir. Seri çıktısı
güvenilmez veri olarak ele alınır. Linux üzerinde yerel derlenmiş referanslar ve üretilmiş test paketi
kullanılır. Linux testleri çekirdek altında çalışan konuklara ana makinenin
dosya sistemini açmaz.

Modülün fiziksel aralığı RAM haritasıyla ve ayrıcalıklı pencerenin sınırıyla
karşılaştırılır. Kullanıcıdan gelen adresler sayfa sayfa çevrilir.
[Çalışma zamanı deneyleri](../tests/libc.py) heap, yığın, TLS ve kayan nokta
durumu için süreçler arası temizliği de sınar. Süreç deneylerinde PID yuvaları ayrıca denetlenir.
Saat sayacından türetilen baytlar tahmin edilebilir. `AT_RANDOM` ve
`getrandom` anahtar üretimi ya da güvenilir entropi kaynağı sağlamaz.

## Varlıklar ve güven sınırları

| Varlık | Tehlike | Öncelik ve sınama |
| --- | --- | --- |
| Çekirdek bütünlüğü | Kullanıcı işlemi kodu, sabitleri veya ayırıcıyı değiştirebilir | P1. Kullanıcı erişimini, çekirdek yazmasını ve veri yürütmeyi ayrı ayrı reddet |
| Süreçler arası gizlilik | Ortak eşleme veya eski sayfa içeriği veri açığa çıkarır | P1. Özel köklerde aynı sanal adrese farklı değer yaz, iade edilen çerçeveyi temizle |
| Kullanıcı dosyaları | İzinsiz okuma, yazma veya silme | P2–P4. AVFS ve disk denetimleri aşağıda, çok kullanıcılı izinler bekliyor |
| Açılış zinciri | İmge ya da güncelleme değiştirilir | P5. Şimdi yükleyiciye güvenilir, imza ve geri alma önlemleri Aşama 6'ya ait |
| Kaynaklar | Bir görev bellek, CPU veya tanıtıcıları tüketir | P1'de ayırıcı tükenmesi ve hatalı görevden geri alma sınanır. Statik ELF için sayfa ve süre sınırı var. [PID sınırları](ARCHITECTURE.md#süreç-kotaları) özel belleği ve işlemci süresini kapsar. Ortak alanlar için ayrı tavanlar var. Adil paylaşım garantisi yok |

## Saldırgan varsayımı

- Yerel kötü niyetli kullanıcı uygulamasını temsil eden sınama programı
  Ring 3 yetkisiyle sınırları dener. Başarı koşulu doğru hata türü, yalnız
  hatalı görevin durması ve diğerinin ilerlemesidir. Çekirdek hatasında güvenli duruş gerekir.
- Bozuk veya kasten hazırlanmış ELF, PE ve AppImage dosyaları güvenilmez.
  Statik ELF için [boyut, taşma, izin ve sınır denetimleri](../tests/apps.py) var.
  Kendi küçük AppImage paketimiz aşağıda ele alınır. PE kapsam dışı.
  Çekirdeğin kendi ELF testi, uygulama yükleyici testi sayılmaz.
- Kötü niyetli USB aygıtı veya sürücü girdisi P4 ve P5 için varsayılır.
  Sabit PIC/PIT, COM1, VGA, PS/2, virtio-net ve IDE profilleri var. Genel sürücü yoktur.
- Fiziksel erişimi olan saldırgan yalnız güvenli açılış aşamasında ele alınır.
  QEMU, ana makine, testçinin GDB/QMP bağlantısı ve derleme araçları güvenilir kabul edilir.
  Bu ayrıcalıklı gözlem kanalları kullanıcıya veya ağa açılmaz.

## Şimdiki sınırlar

| Tehdit veya çalışma | Karar | Tekrar değerlendirme |
| --- | --- | --- |
| Ağ üzerinden uzaktan saldırı | kısmen | Yalnız QEMU ve yerel sınama sunucusu |
| Yan kanal ve spekülatif yürütme | kapsam dışı | Aşama 6 |
| Tedarik zinciri ve derleme ortamının ele geçirilmesi | kapsam dışı | Dağıtım planında ayrı değerlendirme |
| Tam biçimsel doğrulama | kapsam dışı | Bu testlerden çıkarılamaz |
| Fiziksel erişim, donanım güvenli açılışı | kapsam dışı | Aşama 6 |
| Zorunlu erişim denetimi, çok kullanıcılı hesaplar, 32 bit ve ARM | kapsam dışı | Bu pakette hedeflenmiyor |

[Madde durumları ve kanıtlar](SECURITY.md)

## Yeni girdiler

AVFS modülü güvenilmez. [Kayıt ve yol sınırları](../src/files.goose)
uygulanır. Yazılabilir disklerde kesinti ve izin modeli, ağda paket
boyu ve kuyruklar, dinamik yüklemede yorumlayıcı ve taban seçimi,
AppImage'da arşivden kaçış ve kota ayrı kabul gerektirir.
Gerçek aygıtlar, DMA ve firmware doğrulanmadı.

| Girdi ve aşama | Ölçülen koruma | Açık kalan |
| --- | --- | --- |
| 3 · Yollar, tanıtıcılar ve disk | [AVFS](../tests/fileio.py) kökte kalır. [AD01](../tests/disk.py) 8 sektör, sahiplik, uzunluk ve kayıt ilişkilerini sınar | Disk yalnız özel QEMU imajıdır. AD01 için kesinti kurtarması yok. [AD02](../tests/wide.py) ve [AD03](../tests/large.py) iki sürüm ve CRC ile yarım imajı sınar |
| 3 · Kullanıcı belleği ve süreç | [VMA](../tests/vm.py) ve [süreç](../tests/processes.py) birlikte sınanır. Özel sayfalar kopyalanır, dosya konumu paylaşılır | Çok çekirdekli eşzamanlılık ve genel hesap sistemi yok |
| 3 · Soket ve paket | [Paket sınamaları](../tests/network.py) hedef, tampon, port, sıra, uzunluk ve sağlama toplamını denetler. Tek çıkış 10.0.2.2 ve deney portudur | Yerel eş güvenilir. Kayıp, yoğun trafik, kötü niyetli aygıt, DMA yalıtımı ve genel ağ erişim politikası sınanmadı |
| 3 · Yorumlayıcı ve kitaplık | [PIE ve yorumlayıcı](../tests/dynamic.py) yol, izin, ELF yapısı ve bütçe denetiminden geçer. Hata ardından sağlam program yürür | Test kitaplıklarının içeriğine güvenilir. İmza denetimi yok. PIE ve ld.so adreslerinin tahmin edilemezliği kanıtlanmadı |
| 4 · Arşiv ve çıkarılan kod | [Üretilen paket](../tests/test_package.py) ad, boy, kip, bağlantı ve silme denetimlerinden geçer. Dış ELF çalıştırılmaz | Çocuğa ayrı izin alanı sağlanmaz. Dış kaynaktan paket ve eşzamanlı çıkarma denenmedi |
| 6 · Donanım | [VGA ve PS/2](../tests/hardware.py) ile [IDE](../tests/disk.py) sınırlı QEMU aygıtlarında | BIOS, DMA, aygıt arızaları ve imzalı açılış için gerçek donanım kanıtı yok |
