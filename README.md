# Sudachi

<p align="center">
  <img src="https://github.com/user-attachments/assets/55e3eb61-f479-40c1-be9a-6dd0b4c3b400" alt="Sudachi Logo" style="width: 192px" />
</p>
<p align="center">
  <a href="https://github.com/KabosuNeko/sudachi/actions/workflows/ci.yml"><img src="https://github.com/KabosuNeko/sudachi/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue.svg" alt="License" /></a>
  <a href="#y%C3%AAu-c%E1%BA%A7u"><img src="https://img.shields.io/badge/platform-Linux-2ea44f.svg" alt="Platform" /></a>
  <a href="#c%C3%A0i-%C4%91%E1%BA%B7t"><img src="https://img.shields.io/badge/shell-bash-89e051.svg" alt="Bash" /></a>
</p>

Trình phim/TV/anime phụ đề Việt chạy thẳng trong terminal: tìm phim, chọn tập, phát bằng `mpv`/`vlc`, tải tập về máy. Nguồn phim lấy thẳng từ KKPhim và NguonC, đã lọc quảng cáo.

## Điểm chính

- **Hai nguồn**: KKPhim và NguonC; tìm kiếm gộp, lọc quảng cáo
- **Duyệt**: phim mới, anime mới, phim bộ, phim lẻ, hoạt hình, TV shows
- **Tải tập**: `yt-dlp` tải song song nhiều đoạn, thông báo desktop khi xong
- **Poster trong terminal**: preview bằng `chafa` (Kitty/Sixel)
- **Lịch sử, yêu thích, xem tiếp**: mở lại đúng tập; `mpv` nhớ chỗ đang xem dở
- **CLI flags**: tìm nhanh, xem tiếp, phim mới, anime, tiến độ tải

## Yêu cầu

Chỉ hỗ trợ Linux. **Bắt buộc:** `fzf` (>= 0.60) + `jq` + `curl`, kèm `mpv` (khuyên dùng) hoặc `vlc`. Trên Arch/CachyOS, VLC cần thêm `vlc-plugin-dvb` và `vlc-plugin-ffmpeg` mới phát được phim (thiếu thì Sudachi báo và tạm dùng mpv).

**Khuyến nghị thêm:**

| Gói | Dùng cho |
|---|---|
| `chafa` (+ `imagemagick`) | Poster preview trong terminal |
| `yt-dlp` | Tải tập |
| `notify-send` | Thông báo khi tải xong |
| `python3` | Chỉ cần để phát/tải phim nguồn NguonC (proxy cục bộ) |

### Cài theo distro

**Arch**
```bash
sudo pacman -S fzf jq curl mpv yt-dlp chafa imagemagick libnotify
```

**Debian/Ubuntu**
```bash
sudo apt install jq curl mpv libnotify-bin chafa imagemagick
# fzf từ apt quá cũ (Debian 12: 0.38, Ubuntu 24.04: 0.44) — cài bản mới từ
# https://github.com/junegunn/fzf/releases
# yt-dlp từ apt thường bản cũ — cài binary thủ công:
sudo curl -L https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp -o /usr/local/bin/yt-dlp
sudo chmod a+rx /usr/local/bin/yt-dlp
```

**Fedora**
```bash
sudo dnf install fzf jq curl mpv yt-dlp chafa ImageMagick libnotify
```

## Cài đặt

**Chạy trực tiếp (không cần cài):**
```bash
bash -c "$(curl -sL https://raw.githubusercontent.com/KabosuNeko/sudachi/main/sudachi.sh)"
```

**Alias trong `~/.bashrc` / `~/.zshrc` (fish: `~/.config/fish/config.fish`):**
```bash
alias sudachi='bash -c "$(curl -sL https://raw.githubusercontent.com/KabosuNeko/sudachi/main/sudachi.sh)"'
```

## Cách dùng

```bash
sudachi                # Mở màn hình chính
sudachi -s "tên phim"  # Mở màn hình chính, tìm sẵn tên phim
sudachi -c             # Xem tiếp tập gần nhất
sudachi -l             # Danh sách phim mới
sudachi -a             # Danh mục anime
sudachi -d             # Tiến độ và danh sách tải phim
sudachi -h             # Trợ giúp
```

### Màn hình chính

Mở lên là thấy danh sách đang xem dở (mới nhất trước, kèm tập và thời gian). Gõ từ 2 chữ trở lên là tìm cùng lúc trong KKPhim và NguonC; Enter mở danh sách tập, con trỏ nằm sẵn ở tập kế tiếp.

| Phím | Chức năng |
| :--- | :--- |
| **Ctrl+L** | Phim mới cập nhật |
| **Ctrl+A** | Anime mới cập nhật (hoạt hình Nhật của KKPhim) |
| **Ctrl+B** | Khám phá: danh mục KKPhim và NguonC (←/→ chuyển trang) |
| **Ctrl+S** | Yêu thích (Ctrl+X xóa) |
| **Ctrl+D** | Tải về |
| **Ctrl+O** | Cài đặt |
| **Ctrl+X** | Xóa phim khỏi lịch sử |
| **Esc** | Thoát |

Ở các màn khác, Esc quay lại màn trước.

### Phím tắt (chọn tập)

| Phím | Chức năng |
| :--- | :--- |
| **Enter** | Phát tập |
| **Tab** | Tải tập (`~/Downloads/Sudachi-Downloaded`) |
| **Ctrl+Space** | Đánh dấu nhiều tập rồi bấm Tab để tải lần lượt từng tập |
| **Ctrl+F** | Thêm vào yêu thích |
| **Esc** | Quay lại / thoát |

## Cấu hình

Tự tạo tại `~/.config/sudachi/`:

| File | Nội dung |
|---|---|
| `config` | Trình phát (`PLAYER_DEFAULT=mpv` hoặc `vlc`); bản phát ưu tiên (`VERSION_PREF=Vietsub`, `Lồng Tiếng` hoặc `Thuyết Minh`, chọn trong Cài đặt) |
| `history.log` · `favorites.log` · `progress.log` | Lịch sử xem, yêu thích, tập đang xem dở |
| `~/.cache/sudachi/` | Cache API, poster và log tải (`Cài đặt → Xóa cache` để dọn, kể cả các lượt tải đã xong) |

## Nguồn phim

Phim lấy thẳng từ API của **KKPhim** (`phimapi.com`) và **NguonC** (`phim.nguonc.com`). Tìm kiếm hỏi cùng lúc cả hai; cùng một phim ở cả hai kho chỉ hiện một dòng kèm danh sách kho, ví dụ `[kkphim, nguonc]`, và khi mở sẽ hỏi chọn nguồn. Trước 12/2026 Sudachi đọc các kho này qua addon K20; addon đó đã chết (`sc.k-20.xyz` mất tên miền, K20 Anime ngừng cập nhật) nên Sudachi không dùng K20 nữa, nhưng lịch sử và yêu thích KKPhim/NguonC từ thời K20 vẫn mở được.

Riêng KKPhim, Sudachi tự dựng lại playlist: bỏ quảng cáo chèn, giữ các đoạn `convertv` (cảnh phim thật có chữ tài trợ đè lên, khoảng 25 giây mỗi tập). Với mpv, Sudachi ghép các đoạn bằng EDL (file dòng thời gian của mpv) nên đồng hồ chạy liền và tua đúng cả trong đoạn `convertv`; đổi lại, mở tập KKPhim chậm hơn vài giây. VLC không đọc được EDL nên tua ngay trong đoạn `convertv` có thể nhảy sai. NguonC cần `python3` để chạy một proxy cục bộ (CDN của NguonC không phục vụ mpv/yt-dlp trực tiếp). Khi một tập có nhiều bản (Vietsub, Lồng tiếng, Thuyết minh), Sudachi hỏi chọn bản nào, trừ khi đã đặt **Bản phát ưu tiên** trong Cài đặt. Playlist KKPhim bị mã hóa thì phát nguyên bản, không lọc quảng cáo.

Các nguồn đều là bên thứ ba và có thể đổi hoặc chết bất cứ lúc nào. Lịch sử và yêu thích VSMov, AnimeVietsub hay từ các phiên bản cũ hơn có thể không mở được nữa; xóa bằng Ctrl+D trong Yêu thích.

## Credits

UI: [fzf](https://github.com/junegunn/fzf) · Phát phim: [mpv](https://mpv.io/) / [VLC](https://www.videolan.org/vlc/)

MIT License.
