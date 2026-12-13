;;; image-nightmode.el --- Automatic dark mode and color filters for Emacs images -*- lexical-binding: t; -*-

;; Copyright (C) 2023-2026 Tim Lee

;; Author: Tim Lee <hwiorn@gmail.com>
;; Maintainer: Tim Lee <hwiorn@gmail.com>
;; URL: https://github.com/hwiorn/emacs-image-nightmode
;; Version: 0.1.0
;; Package-Requires: ((emacs "27.1"))
;; Keywords: multimedia, extensions, faces, images

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; `image-nightmode' is a standalone package that automatically applies dark
;; mode and eye-friendly color filters to images displayed in Emacs using
;; ImageMagick (`magick' or `convert').
;;
;; Features:
;; - Automatic transformation of images created across Emacs (`org-mode',
;;   `image-mode', `eww', `elfeed', `gnus', `markdown-mode', `nov', etc.)
;;   via `image-nightmode-global-mode' or buffer-local `image-nightmode-mode'.
;; - Eight filter modes: `original', `dark', `sepia', `gray', `nightvision',
;;   `nightvision-gray', `nightvision-red', and `inverted'.
;; - Preserves image layout properties (`:width', `:height', `:scale',
;;   `:ascent', `:margin', `:transform-smoothing', etc.).
;; - In-memory SHA-256 content cache to avoid redundant ImageMagick calls.
;; - Interactive commands to apply or restore filters on the image at point.
;; - Zero external Emacs Lisp dependencies (built-in Emacs 27.1+ only).
;;
;; Quick start:
;;
;;   (require 'image-nightmode)
;;   (setq image-nightmode-image-color 'dark)
;;   (image-nightmode-global-mode 1)

;;; Code:

(require 'cl-lib)
(require 'image)

(defgroup image-nightmode nil
  "Automatic dark mode and color filters for Emacs images."
  :group 'multimedia
  :prefix "image-nightmode-")

(defcustom image-nightmode-convert-command nil
  "Path or name of the ImageMagick executable (`magick' or `convert').
When nil, `image-nightmode' automatically prefers `magick' (ImageMagick 7),
falling back to `convert' (ImageMagick 6)."
  :type '(choice (const :tag "Auto-detect" nil)
                 (string :tag "Executable path"))
  :group 'image-nightmode)

(defcustom image-nightmode-image-color 'dark
  "Default color filter applied to images when night mode is active."
  :type '(choice
          (const :tag "Original (no filter)" original)
          (const :tag "Dark (reduced brightness)" dark)
          (const :tag "Smart Dark (darken bright images, keep dark images dark)" smart-dark)
          (const :tag "Sepia (warm tone)" sepia)
          (const :tag "Gray (grayscale)" gray)
          (const :tag "Night Vision (hue-preserving dark invert)" nightvision)
          (const :tag "Night Vision Gray (inverted grayscale)" nightvision-gray)
          (const :tag "Night Vision Red (red-tinted dark)" nightvision-red)
          (const :tag "Inverted (color negation)" inverted))
  :group 'image-nightmode)

(defcustom image-nightmode-dark-level 30
  "Brightness reduction percentage (0-90) for `dark' mode.
Higher values make the image darker."
  :type 'integer
  :group 'image-nightmode)

(defcustom image-nightmode-smart-dark-level 15
  "Brightness reduction percentage (0-90) for bright images in `smart-dark' mode."
  :type 'integer
  :group 'image-nightmode)

(defcustom image-nightmode-smart-dark-threshold 0.55
  "Mean luminance threshold (0.0-1.0) for `smart-dark' mode.
Images with mean grayscale luminance at or above this threshold are darkened
using hue-preserving inversion; darker images stay dark untouched."
  :type 'float
  :group 'image-nightmode)

(defcustom image-nightmode-auto-refresh-on-select t
  "When non-nil, `image-nightmode-select-mode' refreshes displayed images."
  :type 'boolean
  :group 'image-nightmode)

(defcustom image-nightmode-sepia-level 80
  "Sepia tone threshold percentage (0-100) for `sepia' mode."
  :type 'integer
  :group 'image-nightmode)

(defcustom image-nightmode-gray-level 20
  "Brightness reduction percentage (0-90) for `gray' mode."
  :type 'integer
  :group 'image-nightmode)

(defcustom image-nightmode-nightvision-level 15
  "Brightness reduction percentage (0-90) for `nightvision' mode."
  :type 'integer
  :group 'image-nightmode)

(defcustom image-nightmode-nightvision-gray-level 15
  "Brightness reduction percentage (0-90) for `nightvision-gray' mode."
  :type 'integer
  :group 'image-nightmode)

(defcustom image-nightmode-nightvision-red-level 0
  "Brightness reduction percentage (0-90) for `nightvision-red' mode."
  :type 'integer
  :group 'image-nightmode)

(defcustom image-nightmode-inverted-level 0
  "Brightness reduction percentage (0-90) for `inverted' mode."
  :type 'integer
  :group 'image-nightmode)

(defcustom image-nightmode-supported-types
  '(png jpeg jpg gif webp tiff bmp pbm xpm)
  "List of Emacs image types eligible for automatic transformation.
Vector types such as `svg' are excluded by default to avoid rasterizing
crisp UI icons."
  :type '(repeat symbol)
  :group 'image-nightmode)

(defcustom image-nightmode-excluded-modes
  '(minibuffer-mode minibuffer-inactive-mode)
  "Major modes in which automatic image transformation is skipped."
  :type '(repeat symbol)
  :group 'image-nightmode)

(defcustom image-nightmode-included-modes nil
  "When non-nil, only automatically transform images in these major modes.
When nil, all major modes not in `image-nightmode-excluded-modes' are eligible."
  :type '(repeat symbol)
  :group 'image-nightmode)

(defcustom image-nightmode-excluded-file-regexps nil
  "List of regexps matching image file paths to exclude from transformation.
For example, add \"etc/images/\" to skip Emacs built-in toolbar icons."
  :type '(repeat regexp)
  :group 'image-nightmode)

(defcustom image-nightmode-min-image-size nil
  "Minimum explicit `:width' or `:height' (in pixels) to auto-transform.
When set to an integer (e.g. 32), images with an explicit `:width' or
`:height' smaller than this value are skipped so tiny UI icons stay untouched.
When nil, no size threshold is applied."
  :type '(choice (const :tag "No minimum" nil)
                 (integer :tag "Minimum pixels"))
  :group 'image-nightmode)

(defcustom image-nightmode-only-in-dark-theme nil
  "When non-nil, only apply filters when the current frame has a dark background."
  :type 'boolean
  :group 'image-nightmode)

(defcustom image-nightmode-enable-cache t
  "When non-nil, cache converted image bytes in memory keyed by SHA-256."
  :type 'boolean
  :group 'image-nightmode)

(defcustom image-nightmode-cache-max-entries 256
  "Maximum number of entries retained in the in-memory image cache."
  :type 'integer
  :group 'image-nightmode)

(defvar image-nightmode--in-progress nil
  "Non-nil while `image-nightmode' is transforming an image (re-entrancy guard).")

(defvar image-nightmode--cache (make-hash-table :test 'equal)
  "Cache mapping (SHA256 MODE LEVEL FORMAT) to converted unibyte image data.")

(defconst image-nightmode--preserved-keys
  '(:width :height :max-width :max-height :scale :transform-smoothing
    :ascent :margin :relief :rotation :pointer :map :mask
    :heuristic-mask :index :page)
  "Image specification properties preserved across ImageMagick conversion.")

(defconst image-nightmode--mode-choices
  '(original dark smart-dark sepia gray nightvision nightvision-gray nightvision-red inverted)
  "Valid filter mode symbols.")

;;;###autoload
(defun image-nightmode-clear-cache ()
  "Clear the in-memory `image-nightmode' converted image cache."
  (interactive)
  (clrhash image-nightmode--cache)
  (when (called-interactively-p 'interactive)
    (message "image-nightmode: cache cleared")))

(defun image-nightmode--resolve-convert-command ()
  "Resolve and return the ImageMagick executable path, or nil if unavailable."
  (let ((candidates
         (delq nil
               (list image-nightmode-convert-command
                     "magick"
                     "convert"))))
    (cl-some #'executable-find candidates)))

(defun image-nightmode--clamp (value min-val max-val)
  "Clamp numeric VALUE to the inclusive range [MIN-VAL, MAX-VAL]."
  (max min-val (min max-val value)))

(defun image-nightmode--default-level (mode)
  "Return the default configured level for filter MODE."
  (pcase mode
    ('dark image-nightmode-dark-level)
    ('smart-dark image-nightmode-smart-dark-level)
    ('sepia image-nightmode-sepia-level)
    ('gray image-nightmode-gray-level)
    ('nightvision image-nightmode-nightvision-level)
    ('nightvision-gray image-nightmode-nightvision-gray-level)
    ('nightvision-red image-nightmode-nightvision-red-level)
    ('inverted image-nightmode-inverted-level)
    (_ 0)))

(defun image-nightmode--mode-args (mode level)
  "Return ImageMagick CLI arguments for filter MODE with intensity LEVEL."
  (let ((lvl (or level (image-nightmode--default-level mode))))
    (pcase mode
      ('dark
       (let ((brightness (image-nightmode--clamp (- 100 lvl) 10 100)))
         (list "-modulate" (format "%d,100,100" brightness))))
      ('sepia
       (let ((pct (image-nightmode--clamp lvl 0 100)))
         (list "-colorspace" "sRGB"
               "-sepia-tone" (format "%d%%" pct))))
      ('gray
       (let ((brightness (image-nightmode--clamp (- 100 lvl) 10 100)))
         (list "-colorspace" "Gray"
               "-modulate" (format "%d,100,100" brightness))))
      ('nightvision
       (let ((brightness (image-nightmode--clamp (- 100 lvl) 10 100)))
         (list "-channel" "RGB" "-negate" "+channel"
               "-modulate" (format "%d,100,200" brightness))))
      ('nightvision-gray
       (let ((brightness (image-nightmode--clamp (- 100 lvl) 10 100)))
         (list "-colorspace" "Gray"
               "-channel" "RGB" "-negate" "+channel"
               "-modulate" (format "%d,100,100" brightness))))
      ('nightvision-red
       (let ((brightness (image-nightmode--clamp (- 100 lvl) 10 100)))
         (list "-colorspace" "Gray"
               "-channel" "RGB" "-negate" "+channel"
               "-colorspace" "sRGB"
               "-color-matrix" "1 0 0 0 0.18 0 0 0 0.12"
               "-modulate" (format "%d,100,100" brightness))))
      ('inverted
       (let ((brightness (image-nightmode--clamp (- 100 lvl) 10 100)))
         (list "-channel" "RGB" "-negate" "+channel"
               "-modulate" (format "%d,100,100" brightness))))
      (_ nil))))

(defun image-nightmode--image-p (obj)
  "Return non-nil if OBJ is a valid Emacs image descriptor."
  (and (consp obj) (eq (car obj) 'image)))

(defun image-nightmode--image-type (image)
  "Determine the normalized image type symbol for IMAGE."
  (let* ((spec (cdr image))
         (type (plist-get spec :type))
         (file (plist-get spec :file)))
    (when (or (null type) (eq type 'imagemagick))
      (setq type
            (and (stringp file)
                 (let ((ext (downcase (or (file-name-extension file) ""))))
                   (pcase ext
                     ("png" 'png)
                     ((or "jpg" "jpeg") 'jpeg)
                     ("gif" 'gif)
                     ("webp" 'webp)
                     ((or "tif" "tiff") 'tiff)
                     ("bmp" 'bmp)
                     ("pbm" 'pbm)
                     ("xpm" 'xpm)
                     ("svg" 'svg)
                     (_ (when (fboundp 'image-supported-file-p)
                          (image-supported-file-p file))))))))
    (if (eq type 'jpg) 'jpeg type)))

(defun image-nightmode--image-bytes (image)
  "Return raw unibyte image bytes for IMAGE, or nil if unavailable."
  (let* ((spec (cdr image))
         (data (plist-get spec :data))
         (file (plist-get spec :file)))
    (cond
     ((stringp data)
      (if (multibyte-string-p data)
          (encode-coding-string data 'no-conversion)
        data))
     ((and (stringp file) (file-readable-p file))
      (with-temp-buffer
        (set-buffer-multibyte nil)
        (let ((coding-system-for-read 'no-conversion))
          (insert-file-contents-literally file))
        (buffer-string)))
     (t nil))))

(defun image-nightmode--preserved-properties (image)
  "Extract display and layout properties from IMAGE to preserve after conversion."
  (let ((spec (cdr image))
        (props nil))
    (dolist (key image-nightmode--preserved-keys)
      (when (plist-member spec key)
        (setq props (plist-put props key (plist-get spec key)))))
    props))

(defun image-nightmode--convert-bytes (raw-bytes format args)
  "Run ImageMagick with ARGS on RAW-BYTES of FORMAT and return converted bytes.
Returns nil on failure."
  (let ((cmd (image-nightmode--resolve-convert-command)))
    (if (not cmd)
        (progn
          (message "image-nightmode: ImageMagick (`magick' or `convert') not found")
          nil)
      (let* ((fmt-name (symbol-name format))
             (in-spec (format "%s:-" fmt-name))
             (out-spec (format "%s:-" fmt-name))
             (out-buf (generate-new-buffer " *image-nightmode-out*"))
             (err-file (make-temp-file "image-nightmode-err-"))
             (coding-system-for-read 'binary)
             (coding-system-for-write 'binary))
        (unwind-protect
            (with-temp-buffer
              (set-buffer-multibyte nil)
              (insert raw-bytes)
              (with-current-buffer out-buf
                (set-buffer-multibyte nil))
              (let ((exit-code
                     (apply #'call-process-region
                            (point-min) (point-max)
                            cmd nil (list out-buf err-file) nil
                            (append (list in-spec) args (list out-spec)))))
                (if (and (integerp exit-code) (zerop exit-code)
                         (> (with-current-buffer out-buf (buffer-size)) 0))
                    (with-current-buffer out-buf
                      (buffer-string))
                  (let ((err-msg (with-temp-buffer
                                   (insert-file-contents err-file)
                                   (string-trim (buffer-string)))))
                    (message "image-nightmode: convert failed (exit %s): %s"
                             exit-code err-msg)
                    nil))))
          (when (buffer-live-p out-buf)
            (kill-buffer out-buf))
          (when (file-exists-p err-file)
            (delete-file err-file)))))))

(defun image-nightmode--mean-luminance (raw-bytes format)
  "Return mean grayscale luminance in [0.0, 1.0] for RAW-BYTES of FORMAT, or nil."
  (let ((cmd (image-nightmode--resolve-convert-command)))
    (when cmd
      (let* ((in-spec (format "%s:-" (symbol-name format)))
             (out-buf (generate-new-buffer " *image-nightmode-lum*"))
             (coding-system-for-write 'binary))
        (unwind-protect
            (with-temp-buffer
              (set-buffer-multibyte nil)
              (insert raw-bytes)
              (let ((exit-code
                     (call-process-region
                      (point-min) (point-max)
                      cmd nil (list out-buf nil) nil
                      in-spec "-alpha" "off" "-colorspace" "Gray"
                      "-format" "%[fx:mean]" "info:")))
                (when (and (integerp exit-code) (zerop exit-code))
                  (let ((txt (with-current-buffer out-buf
                               (string-trim (buffer-string)))))
                    (when (string-match-p "\\`[0-9]+\\(\\.[0-9]+\\)?\\'" txt)
                      (string-to-number txt))))))
          (when (buffer-live-p out-buf)
            (kill-buffer out-buf)))))))

;;;###autoload
(defun image-nightmode-transform-image (image &optional mode level)
  "Return a new image descriptor with filter MODE and LEVEL applied to IMAGE.
MODE defaults to `image-nightmode-image-color'.  If MODE is `original',
returns the original untransformed image.  On conversion failure, returns
IMAGE unchanged."
  (let* ((target-mode (or mode image-nightmode-image-color))
         (base-image (or (and (image-nightmode--image-p image)
                              (plist-get (cdr image) :image-nightmode-original))
                         image)))
    (cond
     ((not (image-nightmode--image-p base-image))
      image)
     ((eq target-mode 'original)
      base-image)
     (t
      (let* ((type (image-nightmode--image-type base-image))
             (out-type (if (memq type '(png jpeg gif webp tiff bmp pbm xpm))
                           type
                         'png))
             (effective-level (or level (image-nightmode--default-level target-mode)))
             (raw-bytes (image-nightmode--image-bytes base-image)))
        (if (not raw-bytes)
            image
          (let* ((cache-key (and image-nightmode-enable-cache
                                 (list (secure-hash 'sha256 raw-bytes)
                                       target-mode effective-level out-type
                                       (and (eq target-mode 'smart-dark)
                                            image-nightmode-smart-dark-threshold))))
                 (converted
                  (or (and cache-key
                           (gethash cache-key image-nightmode--cache))
                      (let ((res
                             (if (eq target-mode 'smart-dark)
                                 (let ((lum (image-nightmode--mean-luminance raw-bytes out-type)))
                                   (if (and lum (>= lum image-nightmode-smart-dark-threshold))
                                       (image-nightmode--convert-bytes
                                        raw-bytes out-type
                                        (image-nightmode--mode-args 'nightvision effective-level))
                                     raw-bytes))
                               (let ((args (image-nightmode--mode-args target-mode effective-level)))
                                 (and args
                                      (image-nightmode--convert-bytes raw-bytes out-type args))))))
                        (when (and res cache-key)
                          (when (>= (hash-table-count image-nightmode--cache)
                                    image-nightmode-cache-max-entries)
                            (clrhash image-nightmode--cache))
                          (puthash cache-key res image-nightmode--cache))
                        res))))
            (if (not converted)
                image
              (let ((preserved (image-nightmode--preserved-properties base-image)))
                (cons 'image
                      (append (list :type out-type :data converted)
                              preserved
                              (list :image-nightmode target-mode
                                    :image-nightmode-original base-image))))))))))))

;; Individual pure image transformation helpers

(defun image-nightmode-set-dark-image (image &optional level)
  "Return IMAGE darkened by LEVEL percent."
  (image-nightmode-transform-image image 'dark level))

(defun image-nightmode-set-smart-dark-image (image &optional level)
  "Darken IMAGE adaptively: invert bright images, keep dark images dark.
LEVEL controls dimming percentage for darkened bright images."
  (image-nightmode-transform-image image 'smart-dark level))

(defun image-nightmode-set-sepia-image (image &optional level)
  "Return IMAGE converted to sepia tone at LEVEL percent."
  (image-nightmode-transform-image image 'sepia level))

(defun image-nightmode-set-gray-image (image &optional level)
  "Return IMAGE converted to grayscale darkened by LEVEL percent."
  (image-nightmode-transform-image image 'gray level))

(defun image-nightmode-set-nightvision-image (image &optional level)
  "Return IMAGE with hue-preserving nightvision dark invert and LEVEL dimming."
  (image-nightmode-transform-image image 'nightvision level))

(defun image-nightmode-set-nightvision-gray-image (image &optional level)
  "Return IMAGE with inverted grayscale and LEVEL dimming."
  (image-nightmode-transform-image image 'nightvision-gray level))

(defun image-nightmode-set-nightvision-red-image (image &optional level)
  "Return IMAGE with red-shifted nightvision filter and LEVEL dimming."
  (image-nightmode-transform-image image 'nightvision-red level))

(defun image-nightmode-set-inverted-image (image &optional level)
  "Return IMAGE with inverted colors and LEVEL dimming."
  (image-nightmode-transform-image image 'inverted level))

;; Interactive image-at-point helpers

(defun image-nightmode--find-display-at-point ()
  "Find an image display property or overlay at point.
Returns a plist (:image IMG :kind overlay|text :target OV-OR-BOUNDS), or nil."
  (let ((ov (cl-find-if
             (lambda (o)
               (image-nightmode--image-p (overlay-get o 'display)))
             (overlays-at (point)))))
    (if ov
        (list :image (overlay-get ov 'display) :kind 'overlay :target ov)
      (let ((disp (get-text-property (point) 'display)))
        (when (image-nightmode--image-p disp)
          (let* ((beg (or (previous-single-property-change (1+ (point)) 'display)
                          (point-min)))
                 (end (or (next-single-property-change (point) 'display)
                          (point-max))))
            (list :image disp :kind 'text :target (cons beg end))))))))

(defun image-nightmode--apply-target (entry mode &optional level)
  "Apply filter MODE with optional LEVEL to image display ENTRY."
  (let* ((orig (plist-get entry :image))
         (new-img (image-nightmode-transform-image orig mode level))
         (kind (plist-get entry :kind))
         (target (plist-get entry :target)))
    (pcase kind
      ('overlay
       (overlay-put target 'display new-img))
      ('text
       (with-silent-modifications
         (put-text-property (car target) (cdr target) 'display new-img))))))

(defun image-nightmode--apply-at-point (mode &optional level)
  "Apply filter MODE with optional LEVEL to the image at point."
  (let ((found (image-nightmode--find-display-at-point)))
    (unless found
      (user-error "No image found at point"))
    (image-nightmode--apply-target found mode level)))

(defun image-nightmode--collect-buffer-images ()
  "Collect all image display entries (overlays and text properties) in buffer."
  (let ((entries nil)
        (pos (point-min))
        (end-pos (point-max)))
    (dolist (ov (overlays-in pos end-pos))
      (let ((disp (overlay-get ov 'display)))
        (when (image-nightmode--image-p disp)
          (push (list :image disp :kind 'overlay :target ov) entries))))
    (while (< pos end-pos)
      (let ((next (or (next-single-property-change pos 'display nil end-pos)
                      end-pos))
            (disp (get-text-property pos 'display)))
        (when (image-nightmode--image-p disp)
          (push (list :image disp :kind 'text :target (cons pos next)) entries))
        (setq pos next)))
    (nreverse entries)))

(defun image-nightmode--effective-active-mode (&optional mode)
  "Return MODE or `image-nightmode-image-color' (falling back to `dark')."
  (let ((m (or mode image-nightmode-image-color)))
    (if (eq m 'original) 'dark m)))

;;;###autoload
(defun image-nightmode-dark-image (&optional level)
  "Apply `dark' filter to the image at point with optional LEVEL."
  (interactive "P")
  (image-nightmode--apply-at-point
   'dark (and level (prefix-numeric-value level))))

;;;###autoload
(defun image-nightmode-smart-dark-image (&optional level)
  "Apply `smart-dark' filter to the image at point with optional LEVEL."
  (interactive "P")
  (image-nightmode--apply-at-point
   'smart-dark (and level (prefix-numeric-value level))))

;;;###autoload
(defun image-nightmode-sepia-image (&optional level)
  "Apply `sepia' filter to the image at point with optional LEVEL."
  (interactive "P")
  (image-nightmode--apply-at-point
   'sepia (and level (prefix-numeric-value level))))

;;;###autoload
(defun image-nightmode-gray-image (&optional level)
  "Apply `gray' filter to the image at point with optional LEVEL."
  (interactive "P")
  (image-nightmode--apply-at-point
   'gray (and level (prefix-numeric-value level))))

;;;###autoload
(defun image-nightmode-nightvision-image (&optional level)
  "Apply `nightvision' filter to the image at point with optional LEVEL."
  (interactive "P")
  (image-nightmode--apply-at-point
   'nightvision (and level (prefix-numeric-value level))))

;;;###autoload
(defun image-nightmode-nightvision-gray-image (&optional level)
  "Apply `nightvision-gray' filter to the image at point with optional LEVEL."
  (interactive "P")
  (image-nightmode--apply-at-point
   'nightvision-gray (and level (prefix-numeric-value level))))

;;;###autoload
(defun image-nightmode-nightvision-red-image (&optional level)
  "Apply `nightvision-red' filter to the image at point with optional LEVEL."
  (interactive "P")
  (image-nightmode--apply-at-point
   'nightvision-red (and level (prefix-numeric-value level))))

;;;###autoload
(defun image-nightmode-inverted-image (&optional level)
  "Apply `inverted' filter to the image at point with optional LEVEL."
  (interactive "P")
  (image-nightmode--apply-at-point
   'inverted (and level (prefix-numeric-value level))))

;;;###autoload
(defun image-nightmode-restore-image ()
  "Restore the image at point to its original untransformed state."
  (interactive)
  (image-nightmode--apply-at-point 'original))

;;;###autoload
(defun image-nightmode-toggle-image (&optional mode level)
  "Toggle night mode on the image at point.
If the image is currently filtered, restore the original; otherwise apply
MODE (defaulting to `image-nightmode-image-color') with optional LEVEL."
  (interactive)
  (let ((found (image-nightmode--find-display-at-point)))
    (unless found
      (user-error "No image found at point"))
    (let* ((img (plist-get found :image))
           (active (plist-get (cdr img) :image-nightmode)))
      (if active
          (image-nightmode--apply-target found 'original)
        (image-nightmode--apply-target
         found (image-nightmode--effective-active-mode mode) level)))))

;;;###autoload
(defun image-nightmode-apply-buffer-images (&optional mode level)
  "Apply filter MODE to all images in the current buffer.
MODE defaults to `image-nightmode-image-color'.  Optional LEVEL overrides
intensity.  Returns the number of images updated."
  (interactive)
  (let* ((target-mode (or mode image-nightmode-image-color))
         (entries (image-nightmode--collect-buffer-images))
         (count 0))
    (dolist (entry entries)
      (image-nightmode--apply-target entry target-mode level)
      (setq count (1+ count)))
    (when (called-interactively-p 'interactive)
      (message "image-nightmode: applied `%s' to %d image(s) in buffer"
               target-mode count))
    count))

;;;###autoload
(defun image-nightmode-restore-buffer-images ()
  "Restore all images in the current buffer to their original state.
Returns the number of images restored."
  (interactive)
  (image-nightmode-apply-buffer-images 'original))

;;;###autoload
(defun image-nightmode-toggle-buffer-images (&optional mode level)
  "Toggle night mode on all images in the current buffer.
If any image in the buffer is currently filtered, restore all images to
original; otherwise apply MODE (default `image-nightmode-image-color')."
  (interactive)
  (let* ((entries (image-nightmode--collect-buffer-images))
         (any-filtered
          (cl-some (lambda (entry)
                     (plist-get (cdr (plist-get entry :image)) :image-nightmode))
                   entries))
         (target-mode (if any-filtered
                          'original
                        (image-nightmode--effective-active-mode mode))))
    (dolist (entry entries)
      (image-nightmode--apply-target entry target-mode level))
    (when (called-interactively-p 'interactive)
      (message "image-nightmode: %s %d image(s) in buffer"
               (if any-filtered "restored" (format "applied `%s' to" target-mode))
               (length entries)))
    (length entries)))

;;;###autoload
(defun image-nightmode-apply-all-buffers (&optional mode level)
  "Apply filter MODE across all live buffers.
MODE defaults to `image-nightmode-image-color'.  Optional LEVEL overrides
intensity.  Returns the total number of images updated."
  (interactive)
  (let ((target-mode (or mode image-nightmode-image-color))
        (total 0))
    (dolist (buf (buffer-list))
      (when (buffer-live-p buf)
        (with-current-buffer buf
          (setq total (+ total (image-nightmode-apply-buffer-images target-mode level))))))
    (when (called-interactively-p 'interactive)
      (message "image-nightmode: applied `%s' to %d image(s) across all buffers"
               target-mode total))
    total))

;;;###autoload
(defun image-nightmode-toggle-all-buffers (&optional mode level)
  "Toggle night mode on all images across all live buffers.
If any image across live buffers is filtered, restore all; otherwise apply MODE."
  (interactive)
  (let ((any-filtered nil))
    (dolist (buf (buffer-list))
      (when (and (not any-filtered) (buffer-live-p buf))
        (with-current-buffer buf
          (when (cl-some (lambda (entry)
                           (plist-get (cdr (plist-get entry :image)) :image-nightmode))
                         (image-nightmode--collect-buffer-images))
            (setq any-filtered t)))))
    (let* ((target-mode (if any-filtered
                            'original
                          (image-nightmode--effective-active-mode mode)))
           (total (image-nightmode-apply-all-buffers target-mode level)))
      (when (called-interactively-p 'interactive)
        (message "image-nightmode: %s %d image(s) across all buffers"
                 (if any-filtered "restored" (format "applied `%s' to" target-mode))
                 total))
      total)))

;;;###autoload
(defun image-nightmode-select-mode (mode)
  "Interactively select the active `image-nightmode-image-color' MODE.
When `image-nightmode-auto-refresh-on-select' is non-nil, immediately refreshes
existing images in all buffers (if `image-nightmode-global-mode' is active) or
the current buffer."
  (interactive
   (list (intern
          (completing-read
           (format "Image nightmode filter (current: %s): "
                   image-nightmode-image-color)
           (mapcar #'symbol-name image-nightmode--mode-choices)
           nil t))))
  (setq image-nightmode-image-color mode)
  (when image-nightmode-auto-refresh-on-select
    (if (and (boundp 'image-nightmode-global-mode) image-nightmode-global-mode)
        (image-nightmode-apply-all-buffers mode)
      (image-nightmode-apply-buffer-images mode)))
  (message "image-nightmode: filter set to `%s'" mode))

;; Automatic `create-image' gating and advice

(defvar image-nightmode-mode)
(defvar image-nightmode-global-mode)

(defun image-nightmode--should-apply-p (image)
  "Return non-nil if IMAGE should be automatically transformed."
  (and (not image-nightmode--in-progress)
       (or image-nightmode-global-mode
           image-nightmode-mode)
       (not (eq image-nightmode-image-color 'original))
       (image-nightmode--image-p image)
       (not (plist-get (cdr image) :image-nightmode))
       (or (not image-nightmode-only-in-dark-theme)
           (eq (frame-parameter nil 'background-mode) 'dark))
       (not (apply #'derived-mode-p image-nightmode-excluded-modes))
       (or (null image-nightmode-included-modes)
           (apply #'derived-mode-p image-nightmode-included-modes))
       (let ((type (image-nightmode--image-type image)))
         (memq type image-nightmode-supported-types))
       (let ((file (plist-get (cdr image) :file)))
         (or (not (stringp file))
             (not (cl-some (lambda (re) (string-match-p re file))
                           image-nightmode-excluded-file-regexps))))
       (let* ((spec (cdr image))
              (w (plist-get spec :width))
              (h (plist-get spec :height)))
         (or (null image-nightmode-min-image-size)
             (and (or (not (integerp w)) (>= w image-nightmode-min-image-size))
                  (or (not (integerp h)) (>= h image-nightmode-min-image-size)))))))

(defun image-nightmode--filter-create-image (image)
  "Filter-return advice for `create-image' that applies night mode to IMAGE."
  (if (image-nightmode--should-apply-p image)
      (image-nightmode-transform-image image)
    image))

(defun image-nightmode--any-buffer-enabled-p ()
  "Return non-nil if any live buffer has `image-nightmode-mode' enabled."
  (cl-some (lambda (buf)
             (buffer-local-value 'image-nightmode-mode buf))
           (buffer-list)))

(defun image-nightmode--sync-advice ()
  "Install or remove `create-image' advice based on active modes."
  (if (or image-nightmode-global-mode
          (image-nightmode--any-buffer-enabled-p))
      (unless (advice-member-p #'image-nightmode--filter-create-image 'create-image)
        (advice-add 'create-image :filter-return #'image-nightmode--filter-create-image))
    (advice-remove 'create-image #'image-nightmode--filter-create-image)))

(defvar image-nightmode-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "C-c n t") #'image-nightmode-toggle-image)
    (define-key map (kbd "C-c n T") #'image-nightmode-toggle-buffer-images)
    (define-key map (kbd "C-c n A") #'image-nightmode-apply-buffer-images)
    (define-key map (kbd "C-c n O") #'image-nightmode-restore-buffer-images)
    (define-key map (kbd "C-c n G") #'image-nightmode-apply-all-buffers)
    (define-key map (kbd "C-c n d") #'image-nightmode-dark-image)
    (define-key map (kbd "C-c n a") #'image-nightmode-smart-dark-image)
    (define-key map (kbd "C-c n s") #'image-nightmode-sepia-image)
    (define-key map (kbd "C-c n g") #'image-nightmode-gray-image)
    (define-key map (kbd "C-c n n") #'image-nightmode-nightvision-image)
    (define-key map (kbd "C-c n r") #'image-nightmode-nightvision-red-image)
    (define-key map (kbd "C-c n i") #'image-nightmode-inverted-image)
    (define-key map (kbd "C-c n o") #'image-nightmode-restore-image)
    (define-key map (kbd "C-c n m") #'image-nightmode-select-mode)
    map)
  "Keymap for `image-nightmode-mode'.")

;;;###autoload
(define-minor-mode image-nightmode-mode
  "Buffer-local minor mode for automatic dark mode on images."
  :lighter " ImgNM"
  :group 'image-nightmode
  :keymap image-nightmode-mode-map
  (image-nightmode--sync-advice))

;;;###autoload
(define-minor-mode image-nightmode-global-mode
  "Global minor mode that automatically applies night mode filters to Emacs images."
  :global t
  :lighter " ImgNM"
  :group 'image-nightmode
  (image-nightmode--sync-advice))

(provide 'image-nightmode)
;;; image-nightmode.el ends here
