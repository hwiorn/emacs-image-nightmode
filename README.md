# emacs-imagex-nightmode

Automatic dark mode and eye-friendly color filters for images displayed in Emacs, powered by ImageMagick.

## Features

- **Automatic Dark Mode for All Emacs Images**: Hooks into `create-image` via modern `nadvice` so images in `org-mode`, `image-mode`, `eww`, `elfeed`, `gnus`, `markdown-mode`, `nov.el`, and other modes are transformed automatically.
- **8 Built-in Color Filters**: `original`, `dark`, `sepia`, `gray`, `nightvision`, `nightvision-gray`, `nightvision-red`, and `inverted`.
- **Layout & Property Preservation**: Keeps `:width`, `:height`, `:max-width`, `:max-height`, `:scale`, `:ascent`, `:margin`, `:transform-smoothing`, and related display properties intact.
- **In-Memory SHA-256 Caching**: Avoids repeated ImageMagick invocations for identical images.
- **Fine-Grained Gating**: Filter by major mode (`included`/`excluded`), image type (`svg` excluded by default to preserve crisp UI icons), file path regexps, minimum image size, or dark-theme-only mode.
- **Interactive Image-at-Point Controls**: Apply any filter or restore the original image at point (supports both text-property and overlay images such as Org inline images).
- **Standalone**: Works out of the box with Emacs 27.1+ and no external Emacs Lisp dependencies (optional `image+` compatibility).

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
(package! imagex-nightmode
  :recipe (:host github :repo "hwiorn/emacs-imagex-nightmode"))
```

In `config.el`:

```elisp
(use-package! imagex-nightmode
  :config
  (setq imagex-nightmode-image-color 'dark
        imagex-nightmode-dark-level 30)
  (imagex-nightmode-global-mode 1))
```

### `use-package` + `straight.el`

```elisp
(use-package imagex-nightmode
  :straight (:host github :repo "hwiorn/emacs-imagex-nightmode")
  :custom
  (imagex-nightmode-image-color 'dark)
  (imagex-nightmode-dark-level 30)
  (imagex-nightmode-only-in-dark-theme t)
  :config
  (imagex-nightmode-global-mode 1))
```

### Emacs 30+ `use-package` with `:vc`

```elisp
(use-package imagex-nightmode
  :vc (:url "https://github.com/hwiorn/emacs-imagex-nightmode")
  :custom
  (imagex-nightmode-image-color 'dark)
  :config
  (imagex-nightmode-global-mode 1))
```

### Manual Installation

Clone this repository and add it to your `load-path`:

```elisp
(add-to-list 'load-path "/path/to/emacs-imagex-nightmode")
(require 'imagex-nightmode)
(imagex-nightmode-global-mode 1)
```

## Usage

### Global vs. Buffer-Local Activation

- Enable everywhere:
  ```elisp
  (imagex-nightmode-global-mode 1)
  ```
- Or enable only in specific buffers/modes (e.g., `org-mode` and `eww-mode`):
  ```elisp
  (add-hook 'org-mode-hook #'imagex-nightmode-mode)
  (add-hook 'eww-mode-hook #'imagex-nightmode-mode)
  ```

### Color Filter Modes

Set `imagex-nightmode-image-color` or switch interactively with `M-x imagex-nightmode-select-mode`:

| Mode | Level Variable (Default) | Description |
|---|---|---|
| `original` | — | No filter (pass-through) |
| `dark` | `imagex-nightmode-dark-level` (`30`) | Reduces brightness by `level`% while preserving natural colors |
| `sepia` | `imagex-nightmode-sepia-level` (`80`) | Warm sepia tone (`-sepia-tone LEVEL%`) |
| `gray` | `imagex-nightmode-gray-level` (`20`) | Grayscale with brightness dimming |
| `nightvision` | `imagex-nightmode-nightvision-level` (`15`) | Hue-preserving dark inversion (great for white-background diagrams) |
| `nightvision-gray` | `imagex-nightmode-nightvision-gray-level` (`15`) | Inverted grayscale for dark backgrounds |
| `nightvision-red` | `imagex-nightmode-nightvision-red-level` (`0`) | Red-shifted astronomy/night-vision filter |
| `inverted` | `imagex-nightmode-inverted-level` (`0`) | Direct RGB color inversion |

### Interactive Commands

When `imagex-nightmode-mode` is active (or via `M-x`), you can transform or restore the image at point:

| Command | Default Binding (`imagex-nightmode-mode`) | Action |
|---|---|---|
| `imagex-nightmode-dark-image` | `C-c n d` | Apply `dark` filter to image at point |
| `imagex-nightmode-sepia-image` | `C-c n s` | Apply `sepia` filter to image at point |
| `imagex-nightmode-gray-image` | `C-c n g` | Apply `gray` filter to image at point |
| `imagex-nightmode-nightvision-image` | `C-c n n` | Apply `nightvision` filter to image at point |
| `imagex-nightmode-nightvision-red-image` | `C-c n r` | Apply `nightvision-red` filter to image at point |
| `imagex-nightmode-inverted-image` | `C-c n i` | Apply `inverted` filter to image at point |
| `imagex-nightmode-restore-image` | `C-c n o` | Restore original image at point |
| `imagex-nightmode-select-mode` | `C-c n m` | Select default filter mode interactively |
| `imagex-nightmode-clear-cache` | — | Clear in-memory converted image cache |

Prefix arguments (`C-u 50 M-x imagex-nightmode-dark-image`) override the filter intensity level for that command.

## Configuration Options

```elisp
;; Only transform images when Emacs is using a dark theme
(setq imagex-nightmode-only-in-dark-theme t)

;; Skip tiny UI icons (explicit :width or :height smaller than 32px)
(setq imagex-nightmode-min-image-size 32)

;; Skip built-in Emacs toolbar/UI icons by path regexp
(setq imagex-nightmode-excluded-file-regexps '("etc/images/"))

;; Restrict automatic conversion to specific major modes (nil = all non-excluded modes)
(setq imagex-nightmode-included-modes '(org-mode eww-mode image-mode elfeed-show-mode))

;; Customize cache behavior
(setq imagex-nightmode-enable-cache t
      imagex-nightmode-cache-max-entries 256)

;; Override ImageMagick binary path if needed
(setq imagex-nightmode-convert-command "/opt/homebrew/bin/magick")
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
