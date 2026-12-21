# Avis’te hesapla giriş

**Bu deneme sürümü tek bir yerel hesapla çalışır.** `make console-login` ilk açılışta kullanıcı adını ve parolayı sorar. Önceki `make console` ve `make console-system` deneme oturumları değişmedi.

## Başlatma

Proje dizininde `make login-image` ile boş `build/avis-login.img` kalıbını üretin. `make console-login`, ilk açılışta bu kalıbın `.avis-login.img` adlı özel bir kopyasını oluşturur. Sonraki açılışlarda aynı kopyayı kullanır. Derleme ve `make clean` bu oturumu yenilemez. Çalışma kopyasını paylaşmayın.

Hazır kalıbı aldıysanız arşivdeki orijinali saklayıp boş bir klasörde bir kopya oluşturun. Örneğin, uyumlu bir QEMU kurulumunda seri konsolu şu komutlarla açabilirsiniz.

```sh
umask 077
cp -n avis-login.img oturum.img
qemu-system-x86_64 -machine pc-i440fx-11.1,accel=tcg -cpu qemu64,+rdrand,+smep,+smap \
  -m 128M -smp 1 -nodefaults -display none -no-reboot -vga std \
  -netdev user,id=avis \
  -device virtio-net-pci,disable-modern=on,addr=0x5,mac=52:54:00:12:34:56,romfile=,netdev=avis,rx_queue_size=256,tx_queue_size=256 \
  -serial mon:stdio -boot c -drive if=ide,index=0,format=raw,file=oturum.img
```

1. Kullanıcı adını bir harfle başlatın. En fazla 32 ASCII harf, rakam, kısa çizgi ve alt çizgi kullanabilirsiniz.
2. Yazdırılabilir 15–255 ASCII karakterinden oluşan bir deneme parolasını iki kez girin. Ekranda yıldız da görünmez. Bu konsol Türkçe klavye düzeni ve Unicode girişi sunmaz.
3. `Login` ve `Password` alanlarından giriş yapın. `whoami` hesap adını, `id` sayısal kimliği verir. `logout` kilitler. `exit` oturumu bitirir. Program sonlandıktan sonra seri terminalde Ctrl+A ardından X ile QEMU’dan çıkabilirsiniz.

Hesap, mevcut 1000 numaralı kullanıcıyla eşleşir. Fabrika parolası veya parola sıfırlama arka kapısı yoktur. Kalıbı ilk kez açan kişi hesabı kurar. QEMU’nun denetim konsoluna, ana bilgisayara veya disk dosyasına erişimi olan kişilere karşı fiziksel güvence sağlamaz.

## İnternet ve curl

Yeni `make console-login` diskinde giriş yaptıktan sonra şu komutları kullanabilirsiniz.

```text
curl --version
curl http://example.com/
curl https://example.com/
```

`curl`, `/curl` ve `run /curl` diskteki aynı programı çağırır. `net /program` başka bir programa ağ izni verir. Bu komutlar klavye ve disk yazma yetkisi vermez. Ağ izni verdiğiniz program okuyabildiği dosyaları gönderebilir ve ana makinedeki hizmetlere ulaşabilir. Yalnızca güvendiğiniz programları bu şekilde açın. Çıktıyı ekranda okuyun. Dosyaya indirme ve uzun aktarımlar için kabuğun izin ve işlemci sınırları geçerlidir.

QEMU kullanıcı ağı Ethernet üzerinden konuk IPv4 adresi `10.0.2.15`, ağ geçidi `10.0.2.2` ve DNS sunucusu `10.0.2.3` kullanır. Kablosuz profil gerektirmez. `make console-system`, `make console-disk` ve `make console-linux` da sanal kartı açar. Bunların kalıplarında hazır `curl` yoktur.

[Derleme betiği](../tools/build-curl.sh) kaynakların SHA-256 özetlerini kontrol eder. curl 8.24.0, musl 1.2.6, Mbed TLS 3.6.7 ve 3 Aralık 2026 tarihli CA sertifikaları statik bir kullanıcı programına bağlanır. Yeni kalıbı derlemek için ayrıca internet, Bash, GCC, make, binutils, gzip, bzip2, xz ve sha256sum gerekir. HTTPS denetimi konuğun UTC saatini ve programa gömülü sertifikaları kullanır. Paketler ve kök sertifikalar otomatik güncellenmez.

### Önceki diski koruyarak geçiş

QEMU kapalıyken, `/curl` içermeyen eski giriş diskinden **yeni bir dosya** üretin. Eski disk ve boş alanı yetersiz diskler üzerinde yerinde değişiklik yapılmaz.

```sh
make login-put AVIS_FROM=.avis-login.img AVIS_TO=yeni.img AVIS_PATH=/curl AVIS_FILE=build/net/curl
```

Yukarıdaki QEMU komutunda `file=oturum.img` yerine `file=yeni.img` kullanın. Kopyadaki hesabınıza girin ve bir kez `chmod 700 /curl` çalıştırın. `make console-login` hâlâ eski dosyayı seçer.

## Harici komutlar

`make console-login-busybox`, ayrı `.avis-login-busybox.img` dosyasında [Debian’ın hazır BusyBox paketini](https://packages.debian.org/bookworm/amd64/busybox-static/download) kurar. Temel kalıpta BusyBox yoktur. İlk girişte komut dosyasına çalıştırma izni verin.

```text
chmod 700 /busybox
/busybox uname -s
/busybox printf %s Merhaba
/busybox id
/busybox stty size
tty /busybox cat
```

Son komut yazdığınız satırı tekrar gösterir. Seri hatta boş satırın başında Ctrl+D ile çıkın. `run /program` veya `/program` komutu klavye erişimi vermez. `tty /program` giriş satırını yalnızca kabuk o programı beklerken açar. Çocuk süreçler hesap parolası girişini ve özel ekranı kullanamaz. Tam ekran terminal, ham klavye modu, genel cihaz dosyası desteği ve genel Linux uyumu henüz hazır değil. Mevcut dosya, bellek ve işlemci sınırları geçerlidir.

## Ağ bilgisini gösterme ve gizleme

`wifi` yardım ve donanım durumunu gösterir. Bu sürümde kablosuz ağ sürücüsü yok. QEMU’daki VirtIO Ethernet ile Wi-Fi taraması, erişim noktası veya sinyal ölçümü yapılamaz. Kayıtlar elle girilir. QR okuyucunun metni doğru çözmesi, telefonun o ağa bağlandığını kanıtlamaz.

| Komut | İşlev |
| --- | --- |
| `wifi add` | WPA/WPA2 kişisel ağ adını ve gizli parolayı alır. Aynı adı günceller. |
| `wifi list` | En çok sekiz kayıtlı ağ adını ve sıra numaralarını gösterir. |
| `wifi show 1` | İlk ağın parolasını yerel VGA ekranında gösterir. |
| `wifi qr 1` | İlk ağın [Wi-Fi QR kodunu](https://github.com/zxing/zxing/wiki/Barcode-Contents) yerel VGA ekranında gösterir. |
| `wifi forget 1` | İlk kaydı etkin profilden çıkarır. Daha eski disk kopyalarında iz kalabilir. |

Her işlem hesap parolasını tekrar ister. Ağ adı 1–32, ağ parolası 8–63 yazdırılabilir ASCII karakteridir. **Enter ile hemen, bekleyince 15 saniye içinde gizlenir.** Yalnız seri uçbirimi açtıysanız görüntü için `wifi show 1 tty` veya `wifi qr 1 tty` gerekir. Bu seçenek parola veya QR kodunu seri kayıtlarda bırakabilir. QR da parola içerir. En büyük kodlar için 80×32 veya daha geniş UTF-8 ve ANSI uyumlu terminal kullanın.

## Disk, kurtarma ve testler

16 MiB BIOS/IDE kalıbını, QEMU kapalıyken uyumlu bir x86-64 sanal makineye taşıyabilirsiniz. Fiziksel donanım, USB ve doğrudan UEFI açılışı doğrulanmadı. `login-recover` ve `login-put` yalnızca yeni dosya üretir. Kurtarma, oturum kabuğunu korumak için hesaplı disk ile hesapsız kalıbın karışmasını reddeder.

```sh
make login-recover AVIS_FROM=.avis-login.img AVIS_TO=yenilenmis.img
make login-put AVIS_FROM=yenilenmis.img AVIS_TO=aktarim.img AVIS_PATH=/dosya AVIS_FILE=ornek.txt
```

`/.avis-account` dosyasının erişim modu 0600. Başlıkta kullanıcı adı ve rastgele tuz yer alır. Monocypher ile [Argon2id](https://cheatsheetseries.owasp.org/cheatsheets/Password_Storage_Cheat_Sheet.html) kullanılır. Ayarları 12 MiB, üç geçiş ve tek iş parçacığıdır. XChaCha20-Poly1305 ağ kayıtlarını şifreler ve bütünlüğü denetler. Hesap parolası açık olarak kaydedilmez. Bu koruma tüm diski kapsamaz. Çalışan oturuma ve eski yedeklere erişimi sınırlandırın.

Derlemede [Monocypher](https://monocypher.org/download/) ve [Nayuki QR](https://www.nayuki.io/page/qr-code-generator-library) kullanıcı programına bağlanır. Sürüm ve özet kontrolleri `user/login.mk` içinde bulunur. [Lisanslar](LOGIN-LICENSES.txt) kalıpla birlikte dağıtılır. Derleme bilgisayarında curl, tar, ar, xz ve özet araçları gerekir. Derleme girdilerini ana bilgisayar indirir. Konuk HTTP ve HTTPS isteklerini kendi `/curl` programıyla yapar.

`make login-test` için ayrıca Python, zbarimg, libargon2 ve libsodium gerekir. Testler geçici imaj, rastgele parolalar, bağımsız şifre çözme ve QEMU ekranından QR okuma kullanır. `make login-negative` ayrı bir kopyada parola yankısı, yanlış kullanıcı adı ve QR kaçış hatalarını tek tek deneyip düzeltmeyi doğrular. `make console-test` konsolun eski işlevlerini ve yeni sistem çağrılarının hatalı girdilerini denetler.
