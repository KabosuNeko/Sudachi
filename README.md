<div align="center">

<img src="https://github.com/user-attachments/assets/55e3eb61-f479-40c1-be9a-6dd0b4c3b400" alt="Sudachi logo" width="160" />

# Sudachi

### *Phim, anime phụ đề Việt ngay trong terminal.*

<p>
  <img src="https://img.shields.io/badge/Linux-FCC624?style=for-the-badge&logo=linux&logoColor=black" alt="Linux" />
  <img src="https://img.shields.io/badge/Bash-4EAA25?style=for-the-badge&logo=gnubash&logoColor=white" alt="Bash" />
  <img src="https://img.shields.io/badge/fzf-0.60%2B-5ec8e5?style=for-the-badge" alt="fzf 0.60+" />
  <img src="https://img.shields.io/badge/mpv-VLC-690b54?style=for-the-badge&logo=mpv&logoColor=white" alt="mpv / VLC" />
</p>
<p>
  <a href="https://github.com/KabosuNeko/Sudachi/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/KabosuNeko/Sudachi/ci.yml?style=flat-square&label=tests&color=41cd52" alt="tests" /></a>
  <img src="https://img.shields.io/github/last-commit/KabosuNeko/Sudachi?style=flat-square&color=5ec8e5" alt="last commit" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-f2b134?style=flat-square" alt="MIT" /></a>
</p>

Một file Bash: tìm phim, chọn tập, xem bằng **mpv**/**VLC** hoặc tải về.<br/>
Nguồn **KKPhim** và **NguonC**, **đã lọc quảng cáo**.

<img src="https://github.com/user-attachments/assets/8ca2eeaa-a64d-4081-b571-a758c35d8c3b" alt="Sudachi: lịch sử, tìm kiếm, danh sách tập, anime và khám phá" width="100%" />

[Tính năng](#tính-năng) - [Cài đặt](#cài-đặt) - [Phím tắt](#phím-tắt) - [Dòng lệnh](#dòng-lệnh) - [Nên biết](#nên-biết) - [Dữ liệu](#dữ-liệu)

</div>

## Tính năng

<table>
<tr>
<td width="50%" valign="top">

#### Tìm kiếm
<img src="https://github.com/user-attachments/assets/d81774ea-e9b8-4b90-97d4-034a82194401" alt="Kết quả tìm kiếm với poster và nội dung phim" width="100%" />

Gõ từ 2 chữ là tìm cùng lúc KKPhim và NguonC; một phim ở cả hai kho gộp thành một dòng.

</td>
<td width="50%" valign="top">

#### Danh sách tập
<img src="https://github.com/user-attachments/assets/3e5a9454-331d-46f6-8761-a9a26d0ca393" alt="Danh sách tập, ba tập đã đánh dấu để tải" width="100%" />

Mở sẵn ở tập kế tiếp. <kbd>Enter</kbd> xem, <kbd>Ctrl</kbd> <kbd>Space</kbd> đánh dấu rồi <kbd>Tab</kbd> tải lần lượt.

</td>
</tr>
<tr>
<td width="50%" valign="top">

#### Anime
<img src="https://github.com/user-attachments/assets/afb2e03c-8a41-4948-a49c-78884d99d8e5" alt="Danh sách anime mới cập nhật" width="100%" />

<kbd>Ctrl</kbd> <kbd>A</kbd>: anime mới cập nhật; <kbd>Ctrl</kbd> <kbd>L</kbd>: phim mới. <kbd>←</kbd> <kbd>→</kbd> đổi trang.

</td>
<td width="50%" valign="top">

#### Khám phá
<img src="https://github.com/user-attachments/assets/bd32dcba-aa7c-44c4-9283-c6fe7f3b06d5" alt="Danh mục phim bộ của NguonC" width="100%" />

<kbd>Ctrl</kbd> <kbd>B</kbd>: phim bộ, phim lẻ, hoạt hình, TV shows của cả hai kho.

</td>
</tr>
</table>

- **Xem tiếp**: màn hình chính là danh sách đang xem dở; thoát giữa tập thì lần sau con trỏ vẫn ở tập đó (với mpv); mpv nhớ chỗ dừng trong tập, cả KKPhim lẫn NguonC.
- **Không quảng cáo**: playlist KKPhim được dựng lại không có đoạn quảng cáo chèn, tua vẫn đúng.
- **Tải nền**: yt-dlp tải từng tập một (Tải về hiện cả tập đang chờ), đóng terminal vẫn tải tiếp, xong có thông báo. Có đoạn không tải được thì báo lỗi, bản thiếu nằm ở file `..._thiếu_đoạn.mp4`.
- **Preview**: poster ngay trong terminal (chafa, Kitty/Sixel), năm, quốc gia, thời lượng, thể loại, nội dung.
- **Báo tập mới**: mỗi ngày kiểm tra ngầm phim trong Yêu thích một lần, có tập mới thì báo ở màn hình chính.
- **Tự phát tập kế**: bật trong Cài đặt; xem hết tập thì mở luôn tập sau, thoát mpv là dừng (chỉ với mpv).
- **Bản phát ưu tiên**: chọn sẵn Vietsub, Lồng Tiếng hoặc Thuyết Minh để khỏi hỏi mỗi tập.

## Cài đặt

**1. Gói cần có.** Bắt buộc: `fzf` (>= 0.60), `jq`, `curl`, và `mpv` (khuyên dùng) hoặc `vlc`.
Tùy chọn: `yt-dlp` (tải), `chafa` + `imagemagick` (poster), `python3` (nguồn NguonC), `notify-send` (thông báo).

```bash
# Arch / CachyOS
sudo pacman -S --needed fzf jq curl mpv yt-dlp chafa imagemagick python libnotify
```

```bash
# Fedora
sudo dnf install fzf jq curl mpv yt-dlp chafa ImageMagick python3 libnotify
```

<details>
<summary><b>Debian / Ubuntu</b></summary>

```bash
sudo apt install jq curl mpv chafa imagemagick python3 libnotify-bin
```

fzf của apt quá cũ (Debian 12: 0.38, Ubuntu 24.04: 0.44): lấy bản mới ở [fzf releases](https://github.com/junegunn/fzf/releases). yt-dlp của apt thường lỗi thời:

```bash
sudo curl -L https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp -o /usr/local/bin/yt-dlp
sudo chmod a+rx /usr/local/bin/yt-dlp
```

</details>

**2. Sudachi.** Chép script vào `~/.local/bin` (thư mục này cần nằm trong `PATH`):

```bash
mkdir -p ~/.local/bin && curl -fsSL https://raw.githubusercontent.com/KabosuNeko/Sudachi/main/sudachi.sh -o ~/.local/bin/sudachi && chmod +x ~/.local/bin/sudachi
```

Rồi gõ `sudachi`. Thiếu gói nào Sudachi sẽ báo kèm lệnh cài.

**Arch / CachyOS** có thể cài bằng pacman thay cho hai bước trên: thêm [repo kabosu](https://github.com/KabosuNeko/my-arch-repo#dùng-repo), rồi

```bash
sudo pacman -Syu sudachi-git
```

Cài kiểu này thì cập nhật bằng `pacman -Syu`: `sudachi -u` không ghi đè file của gói, và màn hình chính không nhắc bản mới. Đừng cài gói `sudachi` trên AUR: đó là chương trình khác.

> [!TIP]
> Cập nhật: `sudachi -u` (màn hình chính báo khi có bản mới). Gỡ: `rm ~/.local/bin/sudachi` (dữ liệu ở `~/.config/sudachi` và `~/.cache/sudachi`).

<details>
<summary><b>Chạy thử không cần cài</b></summary>

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/KabosuNeko/Sudachi/main/sudachi.sh)"
```

</details>

## Phím tắt

<table>
<tr>
<td width="50%" valign="top">

#### Màn hình chính

| Phím | |
|---|---|
| gõ chữ | Tìm phim (từ 2 chữ) |
| <kbd>Enter</kbd> | Mở danh sách tập |
| <kbd>Ctrl</kbd> <kbd>L</kbd> | Phim mới cập nhật |
| <kbd>Ctrl</kbd> <kbd>A</kbd> | Anime mới cập nhật |
| <kbd>Ctrl</kbd> <kbd>B</kbd> | Khám phá danh mục |
| <kbd>Ctrl</kbd> <kbd>S</kbd> | Yêu thích |
| <kbd>Ctrl</kbd> <kbd>D</kbd> | Tải về |
| <kbd>Ctrl</kbd> <kbd>O</kbd> | Cài đặt |
| <kbd>Ctrl</kbd> <kbd>X</kbd> | Xóa khỏi lịch sử |
| <kbd>Esc</kbd> | Thoát |

</td>
<td width="50%" valign="top">

#### Danh sách tập

| Phím | |
|---|---|
| <kbd>Enter</kbd> | Xem |
| <kbd>Tab</kbd> | Tải tập |
| <kbd>Ctrl</kbd> <kbd>Space</kbd> | Đánh dấu nhiều tập (rồi <kbd>Tab</kbd>) |
| <kbd>Ctrl</kbd> <kbd>F</kbd> | Thêm vào yêu thích |
| <kbd>Esc</kbd> | Quay lại |

#### Danh sách khác

| Phím | |
|---|---|
| <kbd>←</kbd> <kbd>→</kbd> | Đổi trang |
| <kbd>Ctrl</kbd> <kbd>X</kbd> | Xóa (trong Yêu thích), hủy hoặc xóa lượt tải (trong Tải về) |
| <kbd>Ctrl</kbd> <kbd>R</kbd> | Tải lại, tiếp từ phần đã có (trong Tải về) |
| <kbd>Enter</kbd> | Trong Tải về: xem phim đã tải |
| <kbd>Esc</kbd> | Quay lại |

</td>
</tr>
</table>

## Dòng lệnh

| Lệnh | |
|---|---|
| `sudachi` | Màn hình chính |
| `sudachi -s "tên phim"` | Màn hình chính, tìm sẵn |
| `sudachi -c` | Xem tiếp tập đang dở, hoặc tập kế nếu đã xem hết |
| `sudachi -l` / `-a` | Phim mới / anime mới |
| `sudachi -d` | Tiến độ tải |
| `sudachi -u` | Cập nhật lên bản mới nhất |
| `sudachi -h` | Trợ giúp |

## Nên biết

1. **Nhiều bản phát**: tập có Vietsub, Lồng Tiếng, Thuyết Minh thì Sudachi hỏi chọn, trừ khi đặt **Bản phát ưu tiên** trong Cài đặt.
2. **KKPhim mở chậm hơn vài giây**: Sudachi dựng lại playlist để bỏ quảng cáo. Đoạn `convertv` (cảnh phim thật có chữ tài trợ đè lên, khoảng 25 giây mỗi tập) được giữ. mpv tua chính xác; VLC tua trong đoạn đó có thể nhảy sai.
3. **NguonC cần `python3`**: CDN của NguonC không phục vụ mpv/yt-dlp trực tiếp, Sudachi chạy một proxy cục bộ trên `127.0.0.1`.
4. **VLC trên Arch/CachyOS** cần thêm `vlc-plugin-dvb` và `vlc-plugin-ffmpeg`; thiếu thì Sudachi dùng mpv và báo ở màn hình chính.
5. **Nguồn là bên thứ ba**, có thể đổi hoặc chết bất cứ lúc nào. Lịch sử từ các nguồn cũ (VSMov, AnimeVietsub) không mở được nữa: xóa bằng <kbd>Ctrl</kbd> <kbd>X</kbd>.

## Dữ liệu

| Ở đâu | Gì |
|---|---|
| `~/.config/sudachi/config` | Trình phát (`PLAYER_DEFAULT=mpv` / `vlc`), bản phát ưu tiên (`VERSION_PREF`), tự phát tập kế (`AUTO_NEXT=1`); đổi trong Cài đặt |
| `~/.config/sudachi/*.log` | Lịch sử, yêu thích, tập đang xem, số tập của phim yêu thích |
| `~/.cache/sudachi/` | Cache API, poster, log tải; **Cài đặt > Xóa cache** để dọn |
| `~/Downloads/Sudachi-Downloaded/` | Phim đã tải. Tên đã thuộc phim, tập hoặc bản phát khác thì thêm phần phân biệt, ví dụ `..._(2011).mp4`, `..._(Lồng_Tiếng).mp4`; file ẩn `.sudachi-files` ghi file nào là tập nào |

<div align="center">

<sub>Giao diện [fzf](https://github.com/junegunn/fzf) · phát [mpv](https://mpv.io/) / [VLC](https://www.videolan.org/vlc/) · tải [yt-dlp](https://github.com/yt-dlp/yt-dlp) · MIT License</sub>

</div>
