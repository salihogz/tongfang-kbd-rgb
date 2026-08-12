#!/usr/bin/env bash
#
# rgb kaldırma:  sudo ./uninstall.sh [--purge]
#   --purge  kayıtlı renk ve profilleri de siler (/var/lib/rgb)
#
# clevo_wmi.conf'a dokunmuyoruz: o RGB'nin varlık şartı, aracın değil.
#
# ~/.config/rgb/config'e de dokunmuyoruz, --purge ile bile: orası kullanıcı tercihi
# (dil + tema), makine durumu değil — /var/lib/rgb ile arasındaki fark tam olarak bu.
# Ama bunu söylemek gerekiyor: --purge'ü "her şeyi temizle" sanan kullanıcı kaldırıp
# yeniden kurunca arayüzün eski dilde açılmasının sebebini kodda arar.

set -euo pipefail

(( EUID == 0 )) || { echo "Root gerekli:  sudo $0" >&2; exit 1; }

# Bilinmeyen argümanı reddet. Eskiden sessizce yok sayılıyordu: 'sudo ./uninstall.sh
# purge' (tire unutulmuş) profilleri sildiğini sanan bir kullanıcı bırakıyordu.
case ${1-} in
	''|--purge) ;;
	*) echo "Bilinmeyen argüman: '$1'  (kullanım: $0 [--purge])" >&2; exit 1 ;;
esac
(( $# <= 1 )) || { echo "Fazla argüman  (kullanım: $0 [--purge])" >&2; exit 1; }

readonly LED=/sys/class/leds/rgb:kbd_backlight

systemctl disable --now rgb-restore.service rgb-resume.service 2>/dev/null || true
rm -f /etc/systemd/system/rgb-restore.service /etc/systemd/system/rgb-resume.service
# '|| true' eksikti: install.sh'ın aynı çağrıyı koruduğu yerin asimetrisiydi.
# chroot/konteyner gibi systemd'nin çalışmadığı bir ortamda bu satır 'set -e' ile
# betiği ÖLDÜRÜYORDU — geriye ünite dosyaları silinmiş ama udev kuralı, ikililer,
# .desktop, doküman ve LED izinlerini geri alan chown/chmod (aşağıda) hiç
# çalışmamış bir sistem kalıyordu. Kullanıcı "kaldırdım" sanıp root'suz yazma
# erişimini açık bırakıyordu.
systemctl daemon-reload \
	|| echo "UYARI: 'systemctl daemon-reload' başarısız — devam ediliyor" >&2

rm -f /etc/udev/rules.d/99-rgb-kbd-backlight.rules \
      /etc/udev/rules.d/99-z-rgb-kbd-backlight.rules
# Aynı gerekçe: kural dosyası zaten silindi, 'udevadm control --reload'un
# başarısız olması kalan adımları (izin geri alma, ikili/doküman silme) iptal
# etmemeli — en kötü ihtimalle kural bir sonraki boot'ta düşer.
udevadm control --reload \
	|| echo "UYARI: 'udevadm control --reload' başarısız — devam ediliyor" >&2

# Kuralı silmek çalışan sistemdeki izinleri geri almıyor: LED dosyaları bir sonraki
# boot'a kadar 'video' grubuna yazılabilir kalıyordu. Kaldırma, kurulumun açtığı
# erişimi de kapatmalı — yoksa "kaldırdım" ile "erişim kapandı" aynı şey olmuyor.
for attr in brightness multi_intensity; do
	[[ -e $LED/$attr ]] || continue
	chown root:root "$LED/$attr" 2>/dev/null || true
	chmod 0644 "$LED/$attr" 2>/dev/null || true
done

rm -f /usr/local/bin/rgb /usr/local/bin/rgb-gui
# Güncel yol /usr/local/share/applications (prefix tutarlılığı için oraya
# taşındı). /usr/share/applications'daki eskisi de siliniyor: önceki bir
# kurulumdan kalmış olabilir, kaldırma bunu arkada bırakmamalı.
rm -f /usr/local/share/applications/dev.salih.RgbKbd.desktop \
      /usr/share/applications/dev.salih.RgbKbd.desktop
command -v update-desktop-database >/dev/null 2>&1 \
	&& update-desktop-database -q /usr/local/share/applications 2>/dev/null || true
command -v update-desktop-database >/dev/null 2>&1 \
	&& update-desktop-database -q /usr/share/applications 2>/dev/null || true
rm -rf /usr/local/share/doc/rgb

if [[ ${1-} == --purge ]]; then
	rm -rf /var/lib/rgb
	echo "profiller ve kayıtlı renk silindi"
else
	echo "/var/lib/rgb korundu (silmek için: --purge)"
fi

# Tilde bilerek tırnak içinde ve genişlemiyor: bu bir yol değil, kullanıcıya
# gösterilen metin. $HOME'a genişletmek, sudo ile kaldıranın evini yazardı —
# oysa dosya kullanıcının evinde ve mesajın okuru o.
# shellcheck disable=SC2088
echo "~/.config/rgb korundu (dil ve tema tercihi — kullanıcıya ait, elle silinir)"
# Yolu açıkça yazıyoruz. "dokunulmadan bırakıldı" demek karar doğru olsa bile
# kullanıcıyı dosyayı aramaya bırakıyordu; silmek isteyen bilsin diye adı burada.
# Silmiyoruz çünkü clevo_wmi RGB'nin varlık şartı, aracın değil: kaldırdıktan
# sonra da klavye aydınlatması çalışsın istiyoruz. install.sh da bu yüzden dosyayı
# ezmiyor, yalnızca eksikse satır ekliyor.
echo "/etc/modules-load.d/clevo_wmi.conf korundu (clevo_wmi RGB'nin varlık şartı;"
echo "  silmek istersen elle sil — sonrasında klavye aydınlatması kaybolabilir)"
echo "Kaldırıldı."
