;;; imagex-nightmode.el --- Automatic dark mode and color filters for Emacs images -*- lexical-binding: t; -*-

;; Copyright (C) 2023-2026 Tim Lee

;; Author: Tim Lee <hwiorn@gmail.com>
;; Maintainer: Tim Lee <hwiorn@gmail.com>
;; URL: https://github.com/hwiorn/emacs-imagex-nightmode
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

;; `imagex-nightmode' automatically applies dark mode and eye-friendly color
;; filters to images displayed in Emacs using ImageMagick (`magick' or
;; `convert').
;;
;; Features:
;; - Automatic transformation of images created across Emacs (`org-mode',
;;   `image-mode', `eww', `elfeed', `gnus', `markdown-mode', `nov', etc.)
;;   via `imagex-nightmode-global-mode' or buffer-local `imagex-nightmode-mode'.
;; - Eight filter modes: `original', `dark', `sepia', `gray', `nightvision',
;;   `nightvision-gray', `nightvision-red', and `inverted'.
;; - Preserves image layout properties (`:width', `:height', `:scale',
;;   `:ascent', `:margin', `:transform-smoothing', etc.).
;; - In-memory SHA-256 content cache to avoid redundant ImageMagick calls.
;; - Interactive commands to apply or restore filters on the image at point.
;; - Standalone operation (no hard dependency on `image+').
;;
;; Quick start:
;;
;;   (require 'imagex-nightmode)
;;   (setq imagex-nightmode-image-color 'dark)
;;   (imagex-nightmode-global-mode 1)

;;; Code:

(require 'cl-lib)
(require 'image)

(defgroup imagex-nightmode nil
  "Automatic dark mode and color filters for Emacs images."
  :group 'multimedia
  :prefix "imagex-nightmode-")

(defcustom imagex-nightmode-convert-command nil
  "Path or name of the ImageMagick executable (`magick' or `convert').
When nil, `imagex-nightmode' automatically prefers `magick' (ImageMagick 7),
falling back to `imagex-convert-command' (if `image+' is loaded) or `convert'."
  :type '(choice (const :tag "Auto-detect" nil)
                 (string :tag "Executable path"))
  :group 'imagex-nightmode)

(defcustom imagex-nightmode-image-color 'dark
  "Default color filter applied to images when night mode is active."
  :type '(choice
          (const :tag "Original (no filter)" original)
          (const :tag "Dark (reduced brightness)" dark)
          (const :tag "Sepia (warm tone)" sepia)
          (const :tag "Gray (grayscale)" gray)
          (const :tag "Night Vision (hue-preserving dark invert)" nightvision)
          (const :tag "Night Vision Gray (inverted grayscale)" nightvision-gray)
          (const :tag "Night Vision Red (red-tinted dark)" nightvision-red)
          (const :tag "Inverted (color negation)" inverted))
  :group 'imagex-nightmode)

(defcustom imagex-nightmode-dark-level 30
  "Brightness reduction percentage (0-90) for `dark' mode.
Higher values make the image darker."
  :type 'integer
  :group 'imagex-nightmode)

(defcustom imagex-nightmode-sepia-level 80
  "Sepia tone threshold percentage (0-100) for `sepia' mode."
  :type 'integer
  :group 'imagex-nightmode)

(defcustom imagex-nightmode-gray-level 20
  "Brightness reduction percentage (0-90) for `gray' mode."
  :type 'integer
  :group 'imagex-nightmode)

(defcustom imagex-nightmode-nightvision-level 15
  "Brightness reduction percentage (0-90) for `nightvision' mode."
  :type 'integer
  :group 'imagex-nightmode)

(defcustom imagex-nightmode-nightvision-gray-level 15
  "Brightness reduction percentage (0-90) for `nightvision-gray' mode."
  :type 'integer
  :group 'imagex-nightmode)

(defcustom imagex-nightmode-nightvision-red-level 0
  "Brightness reduction percentage (0-90) for `nightvision-red' mode."
  :type 'integer
  :group 'imagex-nightmode)

(defcustom imagex-nightmode-inverted-level 0
  "Brightness reduction percentage (0-90) for `inverted' mode."
  :type 'integer
  :group 'imagex-nightmode)

(defcustom imagex-nightmode-supported-types
  '(png jpeg jpg gif webp tiff bmp pbm xpm)
  "List of Emacs image types eligible for automatic transformation.
Vector types such as `svg' are excluded by default to avoid rasterizing
crisp UI icons."
  :type '(repeat symbol)
  :group 'imagex-nightmode)

(defcustom imagex-nightmode-excluded-modes
  '(minibuffer-mode minibuffer-inactive-mode)
  "Major modes in which automatic image transformation is skipped."
  :type '(repeat symbol)
  :group 'imagex-nightmode)

(defcustom imagex-nightmode-included-modes nil
  "When non-nil, only automatically transform images in these major modes.
When nil, all major modes not in `imagex-nightmode-excluded-modes' are eligible."
  :type '(repeat symbol)
  :group 'imagex-nightmode)

(defcustom imagex-nightmode-excluded-file-regexps nil
  "List of regexps matching image file paths to exclude from transformation.
For example, add \"etc/images/\" to skip Emacs built-in toolbar icons."
  :type '(repeat regexp)
  :group 'imagex-nightmode)

(defcustom imagex-nightmode-min-image-size nil
  "Minimum explicit `:width' or `:height' (in pixels) to auto-transform.
When set to an integer (e.g. 32), images with an explicit `:width' or
`:height' smaller than this value are skipped so tiny UI icons stay untouched.
When nil, no size threshold is applied."
  :type '(choice (const :tag "No minimum" nil)
                 (integer :tag "Minimum pixels"))
  :group 'imagex-nightmode)

(defcustom imagex-nightmode-only-in-dark-theme nil
  "When non-nil, only apply filters when the current frame has a dark background."
  :type 'boolean
  :group 'imagex-nightmode)

(defcustom imagex-nightmode-enable-cache t
  "When non-nil, cache converted image bytes in memory keyed by SHA-256."
  :type 'boolean
  :group 'imagex-nightmode)

(defcustom imagex-nightmode-cache-max-entries 256
  "Maximum number of entries retained in the in-memory image cache."
  :type 'integer
  :group 'imagex-nightmode)

(defvar imagex-nightmode--in-progress nil
  "Non-nil while `imagex-nightmode' is transforming an image (re-entrancy guard).")

(defvar imagex-nightmode--cache (make-hash-table :test 'equal)
  "Cache mapping (SHA256 MODE LEVEL FORMAT) to converted unibyte image data.")

(defconst imagex-nightmode--preserved-keys
  '(:width :height :max-width :max-height :scale :transform-smoothing
    :ascent :margin :relief :rotation :pointer :map :mask
    :heuristic-mask :index :page)
  "Image specification properties preserved across ImageMagick conversion.")

(defconst imagex-nightmode--mode-choices
  '(original dark sepia gray nightvision nightvision-gray nightvision-red inverted)
  "Valid filter mode symbols.")

;;;###autoload
(defun imagex-nightmode-clear-cache ()
  "Clear the in-memory `imagex-nightmode' converted image cache."
  (interactive)
  (clrhash imagex-nightmode--cache)
  (when (called-interactively-p 'interactive)
    (message "imagex-nightmode: cache cleared")))

(defun imagex-nightmode--resolve-convert-command ()
  "Resolve and return the ImageMagick executable path, or nil if unavailable."
  (let ((candidates
         (delq nil
               (list imagex-nightmode-convert-command
                     "magick"
                     (and (boundp 'imagex-convert-command)
                          (stringp imagex-convert-command)
                          imagex-convert-command)
                     "convert"))))
    (cl-some #'executable-find candidates)))

(defun imagex-nightmode--clamp (value min-val max-val)
  "Clamp numeric VALUE to the inclusive range [MIN-VAL, MAX-VAL]."
  (max min-val (min max-val value)))

(defun imagex-nightmode--default-level (mode)
  "Return the default configured level for filter MODE."
  (pcase mode
    ('dark imagex-nightmode-dark-level)
    ('sepia imagex-nightmode-sepia-level)
    ('gray imagex-nightmode-gray-level)
    ('nightvision imagex-nightmode-nightvision-level)
    ('nightvision-gray imagex-nightmode-nightvision-gray-level)
    ('nightvision-red imagex-nightmode-nightvision-red-level)
    ('inverted imagex-nightmode-inverted-level)
    (_ 0)))

(defun imagex-nightmode--mode-args (mode level)
  "Return ImageMagick CLI arguments for filter MODE with intensity LEVEL."
  (let ((lvl (or level (imagex-nightmode--default-level mode))))
    (pcase mode
      ('dark
       (let ((brightness (imagex-nightmode--clamp (- 100 lvl) 10 100)))
         (list "-modulate" (format "%d,100,100" brightness))))
      ('sepia
       (let ((pct (imagex-nightmode--clamp lvl 0 100)))
         (list "-colorspace" "sRGB"
               "-sepia-tone" (format "%d%%" pct))))
      ('gray
       (let ((brightness (imagex-nightmode--clamp (- 100 lvl) 10 100)))
         (list "-colorspace" "Gray"
               "-modulate" (format "%d,100,100" brightness))))
      ('nightvision
       (let ((brightness (imagex-nightmode--clamp (- 100 lvl) 10 100)))
         (list "-channel" "RGB" "-negate" "+channel"
               "-modulate" (format "%d,100,200" brightness))))
      ('nightvision-gray
       (let ((brightness (imagex-nightmode--clamp (- 100 lvl) 10 100)))
         (list "-colorspace" "Gray"
               "-channel" "RGB" "-negate" "+channel"
               "-modulate" (format "%d,100,100" brightness))))
      ('nightvision-red
       (let ((brightness (imagex-nightmode--clamp (- 100 lvl) 10 100)))
         (list "-colorspace" "Gray"
               "-channel" "RGB" "-negate" "+channel"
               "-colorspace" "sRGB"
               "-color-matrix" "1 0 0 0 0.18 0 0 0 0.12"
               "-modulate" (format "%d,100,100" brightness))))
      ('inverted
       (let ((brightness (imagex-nightmode--clamp (- 100 lvl) 10 100)))
         (list "-channel" "RGB" "-negate" "+channel"
               "-modulate" (format "%d,100,100" brightness))))
      (_ nil))))

(defun imagex-nightmode--image-p (obj)
  "Return non-nil if OBJ is a valid Emacs image descriptor."
  (and (consp obj) (eq (car obj) 'image)))

(defun imagex-nightmode--image-type (image)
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

(defun imagex-nightmode--image-bytes (image)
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

(defun imagex-nightmode--preserved-properties (image)
  "Extract display and layout properties from IMAGE to preserve after conversion."
  (let ((spec (cdr image))
        (props nil))
    (dolist (key imagex-nightmode--preserved-keys)
      (when (plist-member spec key)
        (setq props (plist-put props key (plist-get spec key)))))
    props))

(defun imagex-nightmode--convert-bytes (raw-bytes format args)
  "Run ImageMagick with ARGS on RAW-BYTES of FORMAT and return converted bytes.
Returns nil on failure."
  (let ((cmd (imagex-nightmode--resolve-convert-command)))
    (if (not cmd)
        (progn
          (message "imagex-nightmode: ImageMagick (`magick' or `convert') not found")
          nil)
      (let* ((fmt-name (symbol-name format))
             (in-spec (format "%s:-" fmt-name))
             (out-spec (format "%s:-" fmt-name))
             (out-buf (generate-new-buffer " *imagex-nightmode-out*"))
             (err-file (make-temp-file "imagex-nightmode-err-"))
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
                    (message "imagex-nightmode: convert failed (exit %s): %s"
                             exit-code err-msg)
                    nil))))
          (when (buffer-live-p out-buf)
            (kill-buffer out-buf))
          (when (file-exists-p err-file)
            (delete-file err-file)))))))

;;;###autoload
(defun imagex-nightmode-transform-image (image &optional mode level)
  "Return a new image descriptor with filter MODE and LEVEL applied to IMAGE.
MODE defaults to `imagex-nightmode-image-color'.  If MODE is `original',
returns the original untransformed image.  On conversion failure, returns
IMAGE unchanged."
  (let* ((target-mode (or mode imagex-nightmode-image-color))
         (base-image (or (and (imagex-nightmode--image-p image)
                              (plist-get (cdr image) :imagex-nightmode-original))
                         image)))
    (cond
     ((not (imagex-nightmode--image-p base-image))
      image)
     ((eq target-mode 'original)
      base-image)
     (t
      (let* ((type (imagex-nightmode--image-type base-image))
             (out-type (if (memq type '(png jpeg gif webp tiff bmp pbm xpm))
                           type
                         'png))
             (effective-level (or level (imagex-nightmode--default-level target-mode)))
             (args (imagex-nightmode--mode-args target-mode effective-level))
             (raw-bytes (and args (imagex-nightmode--image-bytes base-image))))
        (if (not raw-bytes)
            image
          (let* ((cache-key (and imagex-nightmode-enable-cache
                                 (list (secure-hash 'sha256 raw-bytes)
                                       target-mode effective-level out-type)))
                 (converted (or (and cache-key
                                     (gethash cache-key imagex-nightmode--cache))
                                (let ((res (imagex-nightmode--convert-bytes
                                            raw-bytes out-type args)))
                                  (when (and res cache-key)
                                    (when (>= (hash-table-count imagex-nightmode--cache)
                                              imagex-nightmode-cache-max-entries)
                                      (clrhash imagex-nightmode--cache))
                                    (puthash cache-key res imagex-nightmode--cache))
                                  res))))
            (if (not converted)
                image
              (let ((preserved (imagex-nightmode--preserved-properties base-image)))
                (cons 'image
                      (append (list :type out-type :data converted)
                              preserved
                              (list :imagex-nightmode target-mode
                                    :imagex-nightmode-original base-image))))))))))))

;; Individual pure image transformation helpers

(defun imagex-nightmode-set-dark-image (image &optional level)
  "Return IMAGE darkened by LEVEL percent."
  (imagex-nightmode-transform-image image 'dark level))

(defun imagex-nightmode-set-sepia-image (image &optional level)
  "Return IMAGE converted to sepia tone at LEVEL percent."
  (imagex-nightmode-transform-image image 'sepia level))

(defun imagex-nightmode-set-gray-image (image &optional level)
  "Return IMAGE converted to grayscale darkened by LEVEL percent."
  (imagex-nightmode-transform-image image 'gray level))

(defun imagex-nightmode-set-nightvision-image (image &optional level)
  "Return IMAGE with hue-preserving nightvision dark invert and LEVEL dimming."
  (imagex-nightmode-transform-image image 'nightvision level))

(defun imagex-nightmode-set-nightvision-gray-image (image &optional level)
  "Return IMAGE with inverted grayscale and LEVEL dimming."
  (imagex-nightmode-transform-image image 'nightvision-gray level))

(defun imagex-nightmode-set-nightvision-red-image (image &optional level)
  "Return IMAGE with red-shifted nightvision filter and LEVEL dimming."
  (imagex-nightmode-transform-image image 'nightvision-red level))

(defun imagex-nightmode-set-inverted-image (image &optional level)
  "Return IMAGE with inverted colors and LEVEL dimming."
  (imagex-nightmode-transform-image image 'inverted level))

;; Interactive image-at-point helpers

(defun imagex-nightmode--find-display-at-point ()
  "Find an image display property or overlay at point.
Returns a plist (:image IMG :kind overlay|text :target OV-OR-BOUNDS), or nil."
  (let ((ov (cl-find-if
             (lambda (o)
               (imagex-nightmode--image-p (overlay-get o 'display)))
             (overlays-at (point)))))
    (if ov
        (list :image (overlay-get ov 'display) :kind 'overlay :target ov)
      (let ((disp (get-text-property (point) 'display)))
        (when (imagex-nightmode--image-p disp)
          (let* ((beg (or (previous-single-property-change (1+ (point)) 'display)
                          (point-min)))
                 (end (or (next-single-property-change (point) 'display)
                          (point-max))))
            (list :image disp :kind 'text :target (cons beg end))))))))

(defun imagex-nightmode--apply-at-point (mode &optional level)
  "Apply filter MODE with optional LEVEL to the image at point."
  (let ((found (imagex-nightmode--find-display-at-point)))
    (unless found
      (user-error "No image found at point"))
    (let* ((orig (plist-get found :image))
           (new-img (imagex-nightmode-transform-image orig mode level))
           (kind (plist-get found :kind))
           (target (plist-get found :target)))
      (pcase kind
        ('overlay
         (overlay-put target 'display new-img))
        ('text
         (with-silent-modifications
           (put-text-property (car target) (cdr target) 'display new-img)))))))

;;;###autoload
(defun imagex-nightmode-dark-image (&optional level)
  "Apply `dark' filter to the image at point with optional LEVEL."
  (interactive "P")
  (imagex-nightmode--apply-at-point
   'dark (and level (prefix-numeric-value level))))

;;;###autoload
(defun imagex-nightmode-sepia-image (&optional level)
  "Apply `sepia' filter to the image at point with optional LEVEL."
  (interactive "P")
  (imagex-nightmode--apply-at-point
   'sepia (and level (prefix-numeric-value level))))

;;;###autoload
(defun imagex-nightmode-gray-image (&optional level)
  "Apply `gray' filter to the image at point with optional LEVEL."
  (interactive "P")
  (imagex-nightmode--apply-at-point
   'gray (and level (prefix-numeric-value level))))

;;;###autoload
(defun imagex-nightmode-nightvision-image (&optional level)
  "Apply `nightvision' filter to the image at point with optional LEVEL."
  (interactive "P")
  (imagex-nightmode--apply-at-point
   'nightvision (and level (prefix-numeric-value level))))

;;;###autoload
(defun imagex-nightmode-nightvision-gray-image (&optional level)
  "Apply `nightvision-gray' filter to the image at point with optional LEVEL."
  (interactive "P")
  (imagex-nightmode--apply-at-point
   'nightvision-gray (and level (prefix-numeric-value level))))

;;;###autoload
(defun imagex-nightmode-nightvision-red-image (&optional level)
  "Apply `nightvision-red' filter to the image at point with optional LEVEL."
  (interactive "P")
  (imagex-nightmode--apply-at-point
   'nightvision-red (and level (prefix-numeric-value level))))

;;;###autoload
(defun imagex-nightmode-inverted-image (&optional level)
  "Apply `inverted' filter to the image at point with optional LEVEL."
  (interactive "P")
  (imagex-nightmode--apply-at-point
   'inverted (and level (prefix-numeric-value level))))

;;;###autoload
(defun imagex-nightmode-restore-image ()
  "Restore the image at point to its original untransformed state."
  (interactive)
  (imagex-nightmode--apply-at-point 'original))

;;;###autoload
(defun imagex-nightmode-select-mode (mode)
  "Interactively select the active `imagex-nightmode-image-color' MODE."
  (interactive
   (list (intern
          (completing-read
           (format "Imagex nightmode filter (current: %s): "
                   imagex-nightmode-image-color)
           (mapcar #'symbol-name imagex-nightmode--mode-choices)
           nil t))))
  (setq imagex-nightmode-image-color mode)
  (message "imagex-nightmode: filter set to `%s'" mode))

;; Automatic `create-image' gating and advice

(defvar imagex-nightmode-mode)
(defvar imagex-nightmode-global-mode)

(defun imagex-nightmode--should-apply-p (image)
  "Return non-nil if IMAGE should be automatically transformed."
  (and (not imagex-nightmode--in-progress)
       (or imagex-nightmode-global-mode
           imagex-nightmode-mode)
       (not (eq imagex-nightmode-image-color 'original))
       (imagex-nightmode--image-p image)
       (not (plist-get (cdr image) :imagex-nightmode))
       (or (not imagex-nightmode-only-in-dark-theme)
           (eq (frame-parameter nil 'background-mode) 'dark))
       (not (apply #'derived-mode-p imagex-nightmode-excluded-modes))
       (or (null imagex-nightmode-included-modes)
           (apply #'derived-mode-p imagex-nightmode-included-modes))
       (let ((type (imagex-nightmode--image-type image)))
         (memq type imagex-nightmode-supported-types))
       (let ((file (plist-get (cdr image) :file)))
         (or (not (stringp file))
             (not (cl-some (lambda (re) (string-match-p re file))
                           imagex-nightmode-excluded-file-regexps))))
       (let* ((spec (cdr image))
              (w (plist-get spec :width))
              (h (plist-get spec :height)))
         (or (null imagex-nightmode-min-image-size)
             (and (or (not (integerp w)) (>= w imagex-nightmode-min-image-size))
                  (or (not (integerp h)) (>= h imagex-nightmode-min-image-size)))))))

(defun imagex-nightmode--filter-create-image (image)
  "Filter-return advice for `create-image' that applies night mode to IMAGE."
  (if (imagex-nightmode--should-apply-p image)
      (imagex-nightmode-transform-image image)
    image))

(defun imagex-nightmode--any-buffer-enabled-p ()
  "Return non-nil if any live buffer has `imagex-nightmode-mode' enabled."
  (cl-some (lambda (buf)
             (buffer-local-value 'imagex-nightmode-mode buf))
           (buffer-list)))

(defun imagex-nightmode--sync-advice ()
  "Install or remove `create-image' advice based on active modes."
  (if (or imagex-nightmode-global-mode
          (imagex-nightmode--any-buffer-enabled-p))
      (unless (advice-member-p #'imagex-nightmode--filter-create-image 'create-image)
        (advice-add 'create-image :filter-return #'imagex-nightmode--filter-create-image))
    (advice-remove 'create-image #'imagex-nightmode--filter-create-image)))

(defvar imagex-nightmode-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "C-c n d") #'imagex-nightmode-dark-image)
    (define-key map (kbd "C-c n s") #'imagex-nightmode-sepia-image)
    (define-key map (kbd "C-c n g") #'imagex-nightmode-gray-image)
    (define-key map (kbd "C-c n n") #'imagex-nightmode-nightvision-image)
    (define-key map (kbd "C-c n r") #'imagex-nightmode-nightvision-red-image)
    (define-key map (kbd "C-c n i") #'imagex-nightmode-inverted-image)
    (define-key map (kbd "C-c n o") #'imagex-nightmode-restore-image)
    (define-key map (kbd "C-c n m") #'imagex-nightmode-select-mode)
    map)
  "Keymap for `imagex-nightmode-mode'.")

;;;###autoload
(define-minor-mode imagex-nightmode-mode
  "Buffer-local minor mode for automatic dark mode on images."
  :lighter " ImgNM"
  :group 'imagex-nightmode
  :keymap imagex-nightmode-mode-map
  (imagex-nightmode--sync-advice))

;;;###autoload
(define-minor-mode imagex-nightmode-global-mode
  "Global minor mode that automatically applies night mode filters to Emacs images."
  :global t
  :lighter " ImgNM"
  :group 'imagex-nightmode
  (imagex-nightmode--sync-advice))

(provide 'imagex-nightmode)
;;; imagex-nightmode.el ends here
