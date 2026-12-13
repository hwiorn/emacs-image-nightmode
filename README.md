# emacs-image-nightmode

[![CI](https://github.com/hwiorn/emacs-image-nightmode/actions/workflows/ci.yml/badge.svg)](https://github.com/hwiorn/emacs-image-nightmode/actions/workflows/ci.yml)
[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)
[![Emacs 27.1+](https://img.shields.io/badge/Emacs-27.1%2B-7F5AB6.svg)](https://www.gnu.org/software/emacs/)

Standalone automatic dark mode and eye-friendly color filters for images displayed in Emacs, powered by ImageMagick.

![image-nightmode demo](assets/demo.gif)

## Features

- **Automatic Dark Mode for All Emacs Images**: Hooks into `create-image` via modern `nadvice` so images in `org-mode`, `image-mode`, `eww`, `elfeed`, `gnus`, `markdown-mode`, `nov.el`, and other modes are transformed automatically.
- **9 Built-in Color Filters**: `original`, `dark`, `smart-dark` (adaptive: darkens bright images while keeping dark images dark), `sepia`, `gray`, `nightvision`, `nightvision-gray`, `nightvision-red`, and `inverted`.
- **Instant Toggle & Bulk Apply**: Toggle a single image at point, toggle or refresh all images in the current buffer, or apply/toggle across every open Emacs buffer.
- **Layout & Property Preservation**: Keeps `:width`, `:height`, `:max-width`, `:max-height`, `:scale`, `:ascent`, `:margin`, `:transform-smoothing`, and related display properties intact.
- **In-Memory SHA-256 Caching**: Avoids repeated ImageMagick invocations for identical images.
- **Fine-Grained Gating**: Filter by major mode (`included`/`excluded`), image type (`svg` excluded by default to preserve crisp UI icons), file path regexps, minimum image size, or dark-theme-only mode.
- **Interactive Image-at-Point Controls**: Apply any filter or restore the original image at point (supports both text-property and overlay images such as Org inline images).
- **Zero External Elisp Dependencies**: Self-contained package built only on standard Emacs 27.1+ libraries (`image`, `cl-lib`, `nadvice`).

## Requirements

- Emacs 27.1 or newer
- [ImageMagick](https://imagemagick.org/) (`magick` for ImageMagick 7, or `convert` for ImageMagick 6)

```bash
# macOS (Homebrew)
brew install imagemagick

# Ubuntu / Debian
sudo apt install imagemagick
```

## Installation

### Doom Emacs

In `packages.el`:

```elisp
(package! image-nightmode
  :recipe (:host github :repo "hwiorn/emacs-image-nightmode"))
```

In `config.el`:

```elisp
(use-package! image-nightmode
  :config
  (setq image-nightmode-image-color 'dark
        image-nightmode-dark-level 30)
  (image-nightmode-global-mode 1))
```

### `use-package` + `straight.el`

```elisp
(use-package image-nightmode
  :straight (:host github :repo "hwiorn/emacs-image-nightmode")
  :custom
  (image-nightmode-image-color 'dark)
  (image-nightmode-dark-level 30)
  (image-nightmode-only-in-dark-theme t)
  :config
  (image-nightmode-global-mode 1))
```

### Emacs 30+ `use-package` with `:vc`

```elisp
(use-package image-nightmode
  :vc (:url "https://github.com/hwiorn/emacs-image-nightmode")
  :custom
  (image-nightmode-image-color 'dark)
  :config
  (image-nightmode-global-mode 1))
```

### Manual Installation

Clone this repository and add it to your `load-path`:

```elisp
(add-to-list 'load-path "/path/to/emacs-image-nightmode")
(require 'image-nightmode)
(image-nightmode-global-mode 1)
```

## Usage

### Global vs. Buffer-Local Activation

- Enable everywhere:
  ```elisp
  (image-nightmode-global-mode 1)
  ```
- Or enable only in specific buffers/modes (e.g., `org-mode` and `eww-mode`):
  ```elisp
  (add-hook 'org-mode-hook #'image-nightmode-mode)
  (add-hook 'eww-mode-hook #'image-nightmode-mode)
  ```

### Color Filter Modes

Set `image-nightmode-image-color` or switch interactively with `M-x image-nightmode-select-mode`:

| Mode | Level Variable (Default) | Description |
|---|---|---|
| `original` | — | No filter (pass-through) |
| `dark` | `image-nightmode-dark-level` (`30`) | Reduces brightness by `level`% while preserving natural colors |
| `smart-dark` | `image-nightmode-smart-dark-level` (`15`) | Adaptive: measures mean luminance (`image-nightmode-smart-dark-threshold`, default `0.55`) — darkens bright images with hue-preserving inversion while leaving already-dark images dark |
| `sepia` | `image-nightmode-sepia-level` (`80`) | Warm sepia tone (`-sepia-tone LEVEL%`) |
| `gray` | `image-nightmode-gray-level` (`20`) | Grayscale with brightness dimming |
| `nightvision` | `image-nightmode-nightvision-level` (`15`) | Hue-preserving dark inversion (great for white-background diagrams) |
| `nightvision-gray` | `image-nightmode-nightvision-gray-level` (`15`) | Inverted grayscale for dark backgrounds |
| `nightvision-red` | `image-nightmode-nightvision-red-level` (`0`) | Red-shifted astronomy/night-vision filter |
| `inverted` | `image-nightmode-inverted-level` (`0`) | Direct RGB color inversion |

### Interactive Commands

When `image-nightmode-mode` is active (or via `M-x`), you can transform or restore the image at point:

| Command | Default Binding (`image-nightmode-mode`) | Action |
|---|---|---|
| `image-nightmode-toggle-image` | `C-c n t` | Toggle night mode on the image at point |
| `image-nightmode-toggle-buffer-images` | `C-c n T` | Toggle night mode on all images in the current buffer |
| `image-nightmode-apply-buffer-images` | `C-c n A` | Apply active filter to all images in the current buffer |
| `image-nightmode-restore-buffer-images` | `C-c n O` | Restore all images in the current buffer to original |
| `image-nightmode-apply-all-buffers` | `C-c n G` | Apply active filter to all images across all live buffers |
| `image-nightmode-toggle-all-buffers` | — | Toggle night mode on all images across all live buffers |
| `image-nightmode-dark-image` | `C-c n d` | Apply `dark` filter to image at point |
| `image-nightmode-smart-dark-image` | `C-c n a` | Apply `smart-dark` filter to image at point |
| `image-nightmode-sepia-image` | `C-c n s` | Apply `sepia` filter to image at point |
| `image-nightmode-gray-image` | `C-c n g` | Apply `gray` filter to image at point |
| `image-nightmode-nightvision-image` | `C-c n n` | Apply `nightvision` filter to image at point |
| `image-nightmode-nightvision-red-image` | `C-c n r` | Apply `nightvision-red` filter to image at point |
| `image-nightmode-inverted-image` | `C-c n i` | Apply `inverted` filter to image at point |
| `image-nightmode-restore-image` | `C-c n o` | Restore original image at point |
| `image-nightmode-select-mode` | `C-c n m` | Select default filter mode (auto-refreshes displayed images) |
| `image-nightmode-clear-cache` | — | Clear in-memory converted image cache |

Prefix arguments (`C-u 50 M-x image-nightmode-dark-image`) override the filter intensity level for that command.

## Configuration Options

```elisp
;; Use adaptive smart-dark mode (darkens bright images, keeps dark images dark)
(setq image-nightmode-image-color 'smart-dark
      image-nightmode-smart-dark-threshold 0.55)

;; Automatically refresh displayed images when switching modes interactively
(setq image-nightmode-auto-refresh-on-select t)

;; Only transform images when Emacs is using a dark theme
(setq image-nightmode-only-in-dark-theme t)

;; Skip tiny UI icons (explicit :width or :height smaller than 32px)
(setq image-nightmode-min-image-size 32)

;; Skip built-in Emacs toolbar/UI icons by path regexp
(setq image-nightmode-excluded-file-regexps '("etc/images/"))

;; Restrict automatic conversion to specific major modes (nil = all non-excluded modes)
(setq image-nightmode-included-modes '(org-mode eww-mode image-mode elfeed-show-mode))

;; Customize cache behavior
(setq image-nightmode-enable-cache t
      image-nightmode-cache-max-entries 256)

;; Override ImageMagick binary path if needed
(setq image-nightmode-convert-command "/opt/homebrew/bin/magick")
```

## Development & Testing

```bash
make compile   # Strict byte-compilation (warnings treated as errors)
make test      # Run ERT test suite (requires ImageMagick)
make clean     # Remove compiled .elc files
```

## Author

Tim Lee `<hwiorn@gmail.com>`

## License

GNU General Public License v3.0 or later. See [LICENSE](LICENSE) for details.
