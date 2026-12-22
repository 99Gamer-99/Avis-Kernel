# Avis tehdit modeli

Avis x86-64 QEMU’da `hello-static` ve statik glibc ile bağlanan
`hello-libc` örneklerini çalıştırır. Aşama 3’e giriş yalnız bu ikinci örneği kapsar.
Windows hedefi seçili programlar, tüm Windows değil.
Model, iki yerleşik görev ile dışarıdan Multiboot modülü olarak verilen
statik ELF64 ve sınırlı PIE programlarının Ring 3 sınırını kapsar. Açılış yükleyicisine
ve komut satırını seçen testçiye güvenilir. Modülün içeriği, sistem çağrısı
numarası, adresler ve uzunluklar güvenilmez girdilerdir. Aynı süreçten iki kullanıcı bağlamı eşzamanlı
çalışabilir. İkinci işlemci kullanıcı adres alanından çıkıp bağlamını teslim
etmeden çekirdek ortak eşlemeleri veya tanıtıcıları değiştirmez.
Bellek yalıtımının sınırı süreçtir.
[Aynı sürecin iki iş parçacığı](../tests/progs/linux-pthread.c) ortak belleği
değiştirebilir. Ayrı iş parçacığı kimlikleri ve yerel değerler birbirlerinin
belleğine erişimi engellemez. COM1’e yalnız sürecin okuyabildiği baytlar gönderilebilir. Seri çıktısı
güvenilmez veri olarak ele alınır. Linux üzerinde yerel derlenmiş referanslar ve üretilmiş test paketi
kullanılır. Linux testleri çekirdek altında çalışan konuklara ana makinenin
dosya sistemini açmaz.

[Etkileşimli profilde](CONSOLE.md) kabuğu ve seri bağlantıyı yöneten
kişiye güvenilir. Kabuğun başlattığı programlar güvenilmeyen Ring 3
kodudur. Normal `run` giriş, dosya değiştirme, yeni çocuk ve ağ haklarını
düşürür. `tty` klavye izni verir. `curl`, `/curl`, `run /curl` ve `net`
ağı açar. Böyle bir program okunabilir verileri dışarı gönderebilir ve
QEMU üzerinden ana makineye veya yerel ağa ulaşabilir. Hedef filtresi yoktur.
Ekran çıktısı güvenilmez kalır. Konsola parola veya gizli veri yazmayın.
PE32+ örneğinde yalnız çıkış ve doğrulanan konsol yazması açıktır.
İki işlemcili deney kullanıcı süreçleri başlamadan sona erer.

Modülün fiziksel aralığı RAM haritasıyla ve ayrıcalıklı pencerenin sınırıyla
karşılaştırılır. Kullanıcıdan gelen adresler sayfa sayfa çevrilir.
[İşlemci denetimleri](../tests/protection.py) çekirdeğin kullanıcı kodunu
çalıştırmasını ve izin penceresi dışında kullanıcı verisine doğrudan
erişmesini engeller. QEMU işlemci modelinin CPUID sonuçlarına güvenilir.
[Çalışma zamanı deneyleri](../tests/libc.py) heap, yığın, TLS ve kayan nokta
durumu için süreçler arası temizliği de sınar. Süreç deneylerinde PID yuvaları ayrıca denetlenir.
[Taşınan çekirdek](../arch/x86_64/relocate.S) ilk sayfada sabit konumdan başlar.
Yükleyiciye ve bağlanmış imajın bütünlüğüne güvenilir. Sınırlı konum sayısı,
adres sızıntısı veya tekrar deneme karşısında gizlilik güvencesi vermez.
Tanı ve ISO imajları aynı adres çeşitliliğini sağlamaz.
Yığın koruması, çekirdek, yığın, mmap, PIE seçimleri, `AT_RANDOM` ve `getrandom` için işlemcinin
RDRAND üretecine ve onu sağlayan sanal makineye güvenilir. Saatten veri
üretilmez. [Intel kılavuzundaki](https://www.intel.com/content/www/us/en/developer/articles/guide/intel-digital-random-number-generator-drng-software-implementation-guide.html)
taşıma bayrağı ve sınırlı tekrar denetimleri uygulanır. [QEMU'nun `-seed` seçeneği](https://www.qemu.org/docs/master/system/invocation.html)
konuk verisini tekrarlanabilir hale getirir. Bu ayar kullanılmaz. Güvenilmeyen
bir sanallaştırıcı, durumun anlık kopyadan geri alınması ve kaynağın fiziksel
kalitesi [arıza testlerinin](../tests/entropy.py) kapsamı dışındadır.

## Varlıklar ve güven sınırları

| Varlık | Tehlike | Öncelik ve sınama |
| --- | --- | --- |
| Çekirdek bütünlüğü | Kullanıcı işlemi kodu, sabitleri veya ayırıcıyı değiştirebilir | P1. Kullanıcı erişimini, çekirdek yazmasını ve veri yürütmeyi ayrı ayrı reddet |
| Süreçler arası gizlilik | Ortak eşleme veya eski sayfa içeriği veri açığa çıkarır | P1. Özel köklerde aynı sanal adrese farklı değer yaz, iade edilen çerçeveyi temizle |
| Kullanıcı dosyaları | İzinsiz okuma, yazma veya silme | P2–P4. [Program başına UID/GID](../tests/identity.py), disk ve AVFS denetimleri aşağıda |
| Açılış zinciri | İmge ya da güncelleme değiştirilir | P5. Şimdi yükleyiciye güvenilir, imza ve geri alma önlemleri Aşama 6'ya ait |
| Kaynaklar | Bir görev bellek, CPU veya tanıtıcıları tüketir | P1'de ayırıcı tükenmesi ve hatalı görevden geri alma sınanır. Statik ELF için sayfa ve süre sınırı var. [PID sınırları](ARCHITECTURE.md#süreç-kotaları) özel belleği ve işlemci süresini kapsar. [Aile sınırları](ARCHITECTURE.md#aile-kaynak-sınırları) bekleyen çocukları ve geçici program değişimini de sayar. Dosya ve soketler aynı tanıtıcı sınırını paylaşır. Ortak alanlar için ayrı tavanlar var. Adil paylaşım garantisi yok |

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

Önyükleyicinin verdiği kimliklere güvenilir. UID ve GID çalıştırılabilir
dosya adından, ortamdan veya disk içeriğinden seçilmez. Bir kullanıcı
diğerinin grubunda olabilir. [Deney](../tests/identity.py) aynı gruptan
okumayı, yazma reddini ve başka bir grubun reddini kapsar. Parolayla
oturum açma, hesap veritabanı ve ek gruplar yoktur.

[İzin matrisi](../tests/permissions.py) dosya sahibi, birincil grup ve diğerleri
için ayrı kararları, geçiş iznini ve izin değişiminden sonra yeniden açmayı
kapsar. Diskteki sahiplik ve kip bilgileri güvenilir bir imajın dosya
politikasını temsil eder. Fiziksel ortama yazabilen birine karşı sahiplik
doğrulaması yapılmaz.

[Tanıtıcı kısıtlaması](../tests/rights.py) tek bir açık dosya veya dizin
için geçerlidir. Bir sürecin kökten yeniden açabileceği dosyaları, daha
önce alınan kopyaları veya diğer süreçlerin tanıtıcılarını kapsamaz.

## Yeni girdiler

[Dizin sınırı deneyi](../tests/paths.py) aynı isimli iç ve dış dosyaları
ayırt eder. `openat2` çağrısında BENEATH üst dizine çıkmayı ve mutlak
bağlantı hedefini reddeder. IN_ROOT kökü seçili dizine taşır. Varsayılan
`openat` kökü tüm birimdir. Bu seçenekler bir süreç yalıtımı sağlamaz.

Güvenilmeyen disk ve AVFS için önyükleyici [media profilini](../tests/media.py)
seçer. Dosya sistemi kaynaklı kodun yüklenmesi ve ortama yazılması engellenir.
Kural çocuk sürece de uygulanır. Harici imaj seçimi ve okuma sırasında aygıtın
aynı veriyi sunması güven sınırındadır. CRC imzalı kaynak kanıtı sağlamaz.
Veriyi yorumlayan bir programın kendi güvenliği bu profile dahil değildir.

AVFS modülü güvenilmez. [Kayıt ve yol sınırları](../src/files.goose)
uygulanır. Yazılabilir disklerde kesinti ve izin modeli, ağda paket
boyu ve kuyruklar, dinamik yüklemede yorumlayıcı ve taban seçimi,
AppImage'da arşivden kaçış ve kota ayrı kabul gerektirir.
Gerçek aygıtlar, DMA ve firmware doğrulanmadı.

| Girdi ve aşama | Ölçülen koruma | Açık kalan |
| --- | --- | --- |
| 3 · Yollar, tanıtıcılar ve disk | [AVFS](../tests/fileio.py) kökte kalır. [AD01](../tests/disk.py) 8 sektör, sahiplik, uzunluk ve kayıt ilişkilerini sınar | Disk yalnız özel QEMU imajıdır. AD01 için kesinti kurtarması yok. [AD02](../tests/wide.py) ve [AD03](../tests/large.py) iki sürüm ve CRC ile yarım imajı sınar |
| 3 · Kullanıcı belleği ve süreç | [VMA](../tests/vm.py) ve [süreç](../tests/processes.py) deneylerinde `fork` özel sayfaları kopyalar, dosya konumunu paylaşır. [İş parçacığı deneyinde](../tests/thread_group.py) adres alanı ortaktır. Geçersiz yığın ve yazılamayan kimlik adresleri reddedilir | Tek işlemcide bir ana iş parçacığı ve bir eş sınandı. İşlemciler arası yarışlar ve genel hesap sistemi kapsam dışındadır |
| 3 · Soket ve paket | [Paket sınamaları](../tests/network.py) hedef, tampon, port, sıra, uzunluk ve sağlama toplamını denetler. [Dış istekler](../tests/internet.py) QEMU kullanıcı ağı üzerinden çıkar | Uzak eş ve DNS yanıtları güvenilmezdir. Kayıp, yoğun trafik, kötü niyetli aygıt, DMA yalıtımı ve genel ağ erişim politikası sınanmadı |
| 3 · Yorumlayıcı ve kitaplık | [PIE ve yorumlayıcı](../tests/dynamic.py) yol, izin, ELF yapısı ve bütçe denetiminden geçer. [Kitaplık kodu](../tests/library.py) dosya aralığı ve yürütme izni denetiminden geçer. Hata ardından sağlam program yürür | Test kitaplıklarının içeriğine güvenilir. İmza denetimi yok. PIE ve ld.so adreslerinin tahmin edilemezliği kanıtlanmadı |
| 4 · Arşiv ve çıkarılan kod | [Üretilen paket](../tests/test_package.py) ad, boy, kip, bağlantı ve silme denetimlerinden geçer. Dış ELF çalıştırılmaz | Çocuğa ayrı izin alanı sağlanmaz. Dış kaynaktan paket ve eşzamanlı çıkarma denenmedi |
| 6 · Donanım | [VGA ve PS/2](../tests/hardware.py) ile [IDE](../tests/disk.py) sınırlı QEMU aygıtlarında | BIOS, DMA, aygıt arızaları ve imzalı açılış için gerçek donanım kanıtı yok |
