;;; image-nightmode-test.el --- Tests for image-nightmode -*- lexical-binding: t; -*-

;; Copyright (C) 2023-2026 Tim Lee

;; Author: Tim Lee <hwiorn@gmail.com>

;;; Commentary:

;; ERT test suite for `image-nightmode'.

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'image-nightmode)

(defvar image-types)

(defvar image-nightmode-test--magick
  (or (executable-find "magick")
      (executable-find "convert"))
  "Path to ImageMagick executable for tests.")

(defun image-nightmode-test--make-png (file color &optional size)
  "Create a solid COLOR PNG image at FILE with SIZE (default \"16x16\")."
  (unless image-nightmode-test--magick
    (ert-skip "ImageMagick (magick/convert) is not installed"))
  (let* ((sz (or size "16x16"))
         (exit-code (call-process image-nightmode-test--magick
                                  nil nil nil
                                  "-size" sz (format "xc:%s" color)
                                  (format "png:%s" file))))
    (unless (zerop exit-code)
      (error "Failed to generate test PNG (exit %s)" exit-code)))
  file)

(defun image-nightmode-test--sample-rgb (image)
  "Return (R G B) integer triple (0..255) of pixel (0,0) in IMAGE."
  (unless image-nightmode-test--magick
    (ert-skip "ImageMagick (magick/convert) is not installed"))
  (let* ((spec (cdr image))
         (data (plist-get spec :data))
         (file (plist-get spec :file))
         (tmp (make-temp-file "image-nm-sample-" nil ".png")))
    (unwind-protect
        (progn
          (cond
           (data
            (let ((coding-system-for-write 'no-conversion))
              (with-temp-file tmp
                (set-buffer-multibyte nil)
                (insert data))))
           (file
            (copy-file file tmp t))
           (t
            (error "Image has neither :data nor :file")))
          (with-temp-buffer
            (let ((exit-code
                   (call-process image-nightmode-test--magick
                                 nil t nil
                                 tmp
                                 "-format" "%[fx:round(255*u.r)] %[fx:round(255*u.g)] %[fx:round(255*u.b)]"
                                 "info:")))
              (unless (zerop exit-code)
                (error "Failed to sample RGB: %s" (buffer-string)))
              (mapcar #'string-to-number
                      (split-string (string-trim (buffer-string)))))))
      (when (file-exists-p tmp)
        (delete-file tmp)))))

(defmacro image-nightmode-test--with-image-support (&rest body)
  "Run BODY with raster image types treated as available in batch mode."
  (declare (indent 0))
  `(let ((image-types '(png jpeg gif webp tiff bmp pbm xpm)))
     (cl-letf (((symbol-function 'image-type-available-p)
                (lambda (type)
                  (memq type image-types))))
       ,@body)))

(ert-deftest image-nightmode-test-detect-convert-command ()
  "ImageMagick command resolution finds a valid executable."
  (unless image-nightmode-test--magick
    (ert-skip "ImageMagick not installed"))
  (let ((cmd (image-nightmode--resolve-convert-command)))
    (should (stringp cmd))
    (should (executable-find cmd))))

(ert-deftest image-nightmode-test-all-color-modes ()
  "All 8 color modes transform images as expected."
  (image-nightmode-test--with-image-support
    (let ((tmp (make-temp-file "image-nm-white-" nil ".png")))
      (unwind-protect
          (progn
            (image-nightmode-test--make-png tmp "rgb(240,240,240)")
            (let ((orig (create-image tmp 'png nil :width 64 :scale 1.5 :ascent 'center)))
              ;; original: unchanged
              (let ((res (image-nightmode-transform-image orig 'original)))
                (should (equal res orig)))

              ;; dark: darker than original white
              (let* ((res (image-nightmode-transform-image orig 'dark 40))
                     (rgb (image-nightmode-test--sample-rgb res)))
                (should (< (nth 0 rgb) 200))
                (should (> (nth 0 rgb) 50))
                (should (eq (plist-get (cdr res) :image-nightmode) 'dark)))

              ;; sepia: warm tone (R > G > B) on midtone pixels
              (let ((sep-tmp (make-temp-file "image-nm-sepia-" nil ".png")))
                (unwind-protect
                    (progn
                      (image-nightmode-test--make-png sep-tmp "rgb(150,150,150)")
                      (let* ((sep-img (create-image sep-tmp 'png))
                             (res (image-nightmode-transform-image sep-img 'sepia 80))
                             (rgb (image-nightmode-test--sample-rgb res)))
                        (should (> (nth 0 rgb) (nth 1 rgb)))
                        (should (> (nth 1 rgb) (nth 2 rgb)))
                        (should (eq (plist-get (cdr res) :image-nightmode) 'sepia))))
                  (when (file-exists-p sep-tmp)
                    (delete-file sep-tmp))))

              ;; gray: R == G == B
              (let* ((res (image-nightmode-transform-image orig 'gray 20))
                     (rgb (image-nightmode-test--sample-rgb res)))
                (should (<= (abs (- (nth 0 rgb) (nth 1 rgb))) 2))
                (should (<= (abs (- (nth 1 rgb) (nth 2 rgb))) 2))
                (should (eq (plist-get (cdr res) :image-nightmode) 'gray)))

              ;; inverted: bright white becomes dark (< 40)
              (let* ((res (image-nightmode-transform-image orig 'inverted 0))
                     (rgb (image-nightmode-test--sample-rgb res)))
                (should (< (nth 0 rgb) 40))
                (should (< (nth 1 rgb) 40))
                (should (< (nth 2 rgb) 40))
                (should (eq (plist-get (cdr res) :image-nightmode) 'inverted)))

              ;; nightvision: bright white becomes dark
              (let* ((res (image-nightmode-transform-image orig 'nightvision 15))
                     (rgb (image-nightmode-test--sample-rgb res)))
                (should (< (nth 0 rgb) 60))
                (should (eq (plist-get (cdr res) :image-nightmode) 'nightvision)))

              ;; nightvision-gray: inverted grayscale
              (let* ((res (image-nightmode-transform-image orig 'nightvision-gray 10))
                     (rgb (image-nightmode-test--sample-rgb res)))
                (should (< (nth 0 rgb) 60))
                (should (<= (abs (- (nth 0 rgb) (nth 2 rgb))) 2))
                (should (eq (plist-get (cdr res) :image-nightmode) 'nightvision-gray)))

              ;; nightvision-red: red-shifted dark output
              (let ((mid-tmp (make-temp-file "image-nm-mid-" nil ".png")))
                (unwind-protect
                    (progn
                      (image-nightmode-test--make-png mid-tmp "rgb(80,80,80)")
                      (let* ((mid-img (create-image mid-tmp 'png))
                             (res (image-nightmode-transform-image mid-img 'nightvision-red 0))
                             (rgb (image-nightmode-test--sample-rgb res)))
                        (should (> (nth 0 rgb) (nth 1 rgb)))
                        (should (> (nth 0 rgb) (nth 2 rgb)))
                        (should (eq (plist-get (cdr res) :image-nightmode) 'nightvision-red))))
                  (when (file-exists-p mid-tmp)
                    (delete-file mid-tmp))))))
        (when (file-exists-p tmp)
          (delete-file tmp))))))

(ert-deftest image-nightmode-test-preserves-image-properties ()
  "Transformed image preserves display properties like :width, :scale, :ascent."
  (image-nightmode-test--with-image-support
    (let ((tmp (make-temp-file "image-nm-props-" nil ".png")))
      (unwind-protect
          (progn
            (image-nightmode-test--make-png tmp "white")
            (let* ((orig (create-image tmp 'png nil
                                       :width 120
                                       :height 80
                                       :scale 1.25
                                       :ascent 'center
                                       :margin '(4 . 4)
                                       :transform-smoothing t))
                   (res (image-nightmode-transform-image orig 'dark 30))
                   (spec (cdr res)))
              (should (equal (plist-get spec :width) 120))
              (should (equal (plist-get spec :height) 80))
              (should (equal (plist-get spec :scale) 1.25))
              (should (equal (plist-get spec :ascent) 'center))
              (should (equal (plist-get spec :margin) '(4 . 4)))
              (should (equal (plist-get spec :transform-smoothing) t))))
        (when (file-exists-p tmp)
          (delete-file tmp))))))

(ert-deftest image-nightmode-test-global-mode-auto-applies ()
  "Enabling `image-nightmode-global-mode' automatically darkens `create-image'."
  (image-nightmode-test--with-image-support
    (let ((tmp (make-temp-file "image-nm-global-" nil ".png"))
          (image-nightmode-image-color 'dark)
          (image-nightmode-dark-level 35)
          (image-nightmode-only-in-dark-theme nil))
      (unwind-protect
          (progn
            (image-nightmode-test--make-png tmp "white")
            (image-nightmode-clear-cache)
            (image-nightmode-global-mode 1)
            (should (advice-member-p #'image-nightmode--filter-create-image 'create-image))
            (let* ((img (create-image tmp 'png))
                   (rgb (image-nightmode-test--sample-rgb img)))
              (should (eq (plist-get (cdr img) :image-nightmode) 'dark))
              (should (< (nth 0 rgb) 200)))
            (image-nightmode-global-mode -1)
            (should-not (advice-member-p #'image-nightmode--filter-create-image 'create-image))
            (let* ((img (create-image tmp 'png))
                   (rgb (image-nightmode-test--sample-rgb img)))
              (should-not (plist-get (cdr img) :image-nightmode))
              (should (= (nth 0 rgb) 255))))
        (image-nightmode-global-mode -1)
        (when (file-exists-p tmp)
          (delete-file tmp))))))

(ert-deftest image-nightmode-test-buffer-local-mode ()
  "Buffer-local `image-nightmode-mode' only transforms images in enabled buffers."
  (image-nightmode-test--with-image-support
    (let ((tmp (make-temp-file "image-nm-local-" nil ".png"))
          (image-nightmode-image-color 'dark)
          (image-nightmode-only-in-dark-theme nil))
      (unwind-protect
          (progn
            (image-nightmode-test--make-png tmp "white")
            (image-nightmode-global-mode -1)
            (with-temp-buffer
              (image-nightmode-mode 1)
              (let ((img (create-image tmp 'png)))
                (should (eq (plist-get (cdr img) :image-nightmode) 'dark)))
              (with-temp-buffer
                (let ((img (create-image tmp 'png)))
                  (should-not (plist-get (cdr img) :image-nightmode))))
              (image-nightmode-mode -1))
            (should-not (advice-member-p #'image-nightmode--filter-create-image 'create-image)))
        (image-nightmode-global-mode -1)
        (when (file-exists-p tmp)
          (delete-file tmp))))))

(ert-deftest image-nightmode-test-excluded-modes-and-types ()
  "Excluded major modes and unsupported image types are not transformed."
  (image-nightmode-test--with-image-support
    (let ((tmp (make-temp-file "image-nm-excl-" nil ".png"))
          (image-nightmode-image-color 'dark)
          (image-nightmode-only-in-dark-theme nil)
          (image-nightmode-excluded-modes '(fundamental-mode)))
      (unwind-protect
          (progn
            (image-nightmode-test--make-png tmp "white")
            (image-nightmode-global-mode 1)
            (with-temp-buffer
              (fundamental-mode)
              (let ((img (create-image tmp 'png)))
                (should-not (plist-get (cdr img) :image-nightmode))))
            (let ((image-nightmode-excluded-modes nil)
                  (image-nightmode-supported-types '(jpeg)))
              (let ((img (create-image tmp 'png)))
                (should-not (plist-get (cdr img) :image-nightmode)))))
        (image-nightmode-global-mode -1)
        (when (file-exists-p tmp)
          (delete-file tmp))))))

(ert-deftest image-nightmode-test-cache-reuse ()
  "Repeated conversions of the same image hit the cache."
  (image-nightmode-test--with-image-support
    (let ((tmp (make-temp-file "image-nm-cache-" nil ".png"))
          (image-nightmode-enable-cache t))
      (unwind-protect
          (progn
            (image-nightmode-test--make-png tmp "white")
            (image-nightmode-clear-cache)
            (let ((orig (create-image tmp 'png)))
              (let ((first (image-nightmode-transform-image orig 'dark 30))
                    (count-before (hash-table-count image-nightmode--cache)))
                (should (= count-before 1))
                (let ((second (image-nightmode-transform-image orig 'dark 30)))
                  (should (equal (plist-get (cdr first) :data)
                                 (plist-get (cdr second) :data)))
                  (should (= (hash-table-count image-nightmode--cache) 1))))))
        (image-nightmode-clear-cache)
        (when (file-exists-p tmp)
          (delete-file tmp))))))

(ert-deftest image-nightmode-test-interactive-buffer-image-and-restore ()
  "Applying a filter to text-property and overlay images at point and restoring works."
  (image-nightmode-test--with-image-support
    (let ((tmp (make-temp-file "image-nm-buf-" nil ".png")))
      (unwind-protect
          (progn
            (image-nightmode-test--make-png tmp "white")
            ;; Text-property display image (e.g. insert-image / image-mode / eww)
            (with-temp-buffer
              (let ((orig (create-image tmp 'png)))
                (insert-image orig "img")
                (goto-char (point-min))
                (image-nightmode-dark-image 40)
                (let ((disp (get-text-property (point-min) 'display)))
                  (should (eq (plist-get (cdr disp) :image-nightmode) 'dark)))
                (image-nightmode-restore-image)
                (let ((disp (get-text-property (point-min) 'display)))
                  (should-not (plist-get (cdr disp) :image-nightmode)))))
            ;; Overlay display image (e.g. org-display-inline-images)
            (with-temp-buffer
              (insert "[[file:img.png]]")
              (let ((ov (make-overlay (point-min) (point-max)))
                    (orig (create-image tmp 'png)))
                (overlay-put ov 'display orig)
                (goto-char (point-min))
                (image-nightmode-sepia-image 80)
                (should (eq (plist-get (cdr (overlay-get ov 'display)) :image-nightmode) 'sepia))
                (image-nightmode-restore-image)
                (should-not (plist-get (cdr (overlay-get ov 'display)) :image-nightmode)))))
        (when (file-exists-p tmp)
          (delete-file tmp))))))

(ert-deftest image-nightmode-test-smart-dark-mode ()
  "Smart dark mode darkens bright images while keeping dark images dark."
  (image-nightmode-test--with-image-support
    (let ((bright-tmp (make-temp-file "image-nm-bright-" nil ".png"))
          (dark-tmp (make-temp-file "image-nm-dark-" nil ".png")))
      (unwind-protect
          (progn
            (image-nightmode-test--make-png bright-tmp "rgb(240,240,240)")
            (image-nightmode-test--make-png dark-tmp "rgb(25,25,25)")
            (let* ((bright-img (create-image bright-tmp 'png))
                   (bright-res (image-nightmode-transform-image bright-img 'smart-dark))
                   (bright-rgb (image-nightmode-test--sample-rgb bright-res)))
              (should (< (nth 0 bright-rgb) 60))
              (should (eq (plist-get (cdr bright-res) :image-nightmode) 'smart-dark)))
            (let* ((dark-img (create-image dark-tmp 'png))
                   (dark-res (image-nightmode-transform-image dark-img 'smart-dark))
                   (dark-rgb (image-nightmode-test--sample-rgb dark-res)))
              (should (< (nth 0 dark-rgb) 40))
              (should (eq (plist-get (cdr dark-res) :image-nightmode) 'smart-dark)))
            ;; Dark RGBA PNG with opaque alpha channel must still stay dark
            (let ((rgba-tmp (make-temp-file "image-nm-dark-rgba-" nil ".png")))
              (unwind-protect
                  (progn
                    (call-process image-nightmode-test--magick
                                  nil nil nil
                                  "-size" "16x16" "xc:rgba(25,25,25,1)"
                                  (format "png32:%s" rgba-tmp))
                    (let* ((rgba-img (create-image rgba-tmp 'png))
                           (rgba-res (image-nightmode-transform-image rgba-img 'smart-dark))
                           (rgba-rgb (image-nightmode-test--sample-rgb rgba-res)))
                      (should (< (nth 0 rgba-rgb) 40))
                      (should (eq (plist-get (cdr rgba-res) :image-nightmode) 'smart-dark))))
                (when (file-exists-p rgba-tmp) (delete-file rgba-tmp)))))
        (when (file-exists-p bright-tmp) (delete-file bright-tmp))
        (when (file-exists-p dark-tmp) (delete-file dark-tmp))))))

(ert-deftest image-nightmode-test-toggle-single-and-buffer-images ()
  "Toggling single image, buffer images, and applying across all buffers works."
  (image-nightmode-test--with-image-support
    (let ((tmp (make-temp-file "image-nm-toggle-" nil ".png"))
          (image-nightmode-image-color 'dark))
      (unwind-protect
          (progn
            (image-nightmode-test--make-png tmp "white")
            (with-temp-buffer
              (let ((img1 (create-image tmp 'png))
                    (img2 (create-image tmp 'png)))
                (insert-image img1 "img1")
                (insert " ")
                (let ((beg (point)))
                  (insert "[[file:img2.png]]")
                  (let ((ov (make-overlay beg (point))))
                    (overlay-put ov 'display img2)))
                ;; Toggle single image at point: off -> on -> off
                (goto-char (point-min))
                (image-nightmode-toggle-image)
                (should (eq (plist-get (cdr (get-text-property (point-min) 'display))
                                       :image-nightmode)
                            'dark))
                (image-nightmode-toggle-image)
                (should-not (plist-get (cdr (get-text-property (point-min) 'display))
                                       :image-nightmode))
                ;; Apply to all images in buffer
                (should (= (image-nightmode-apply-buffer-images 'sepia) 2))
                (should (eq (plist-get (cdr (get-text-property (point-min) 'display))
                                       :image-nightmode)
                            'sepia))
                ;; Toggle buffer images: currently filtered -> restores all
                (image-nightmode-toggle-buffer-images)
                (should-not (plist-get (cdr (get-text-property (point-min) 'display))
                                       :image-nightmode))
                ;; Toggle buffer images again: currently unfiltered -> applies default filter
                (image-nightmode-toggle-buffer-images)
                (should (eq (plist-get (cdr (get-text-property (point-min) 'display))
                                       :image-nightmode)
                            'dark))
                ;; Apply across all live buffers
                (let ((image-nightmode-image-color 'nightvision))
                  (should (>= (image-nightmode-apply-all-buffers) 2))
                  (should (eq (plist-get (cdr (get-text-property (point-min) 'display))
                                         :image-nightmode)
                              'nightvision)))
                ;; Toggle across all live buffers -> restores all
                (image-nightmode-toggle-all-buffers)
                (should-not (plist-get (cdr (get-text-property (point-min) 'display))
                                       :image-nightmode)))))
        (when (file-exists-p tmp)
          (delete-file tmp))))))

(provide 'image-nightmode-test)
;;; image-nightmode-test.el ends here
