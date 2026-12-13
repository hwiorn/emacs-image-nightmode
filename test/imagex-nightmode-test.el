;;; imagex-nightmode-test.el --- Tests for imagex-nightmode -*- lexical-binding: t; -*-

;; Copyright (C) 2023-2026 Tim Lee

;; Author: Tim Lee <hwiorn@gmail.com>

;;; Commentary:

;; ERT test suite for `imagex-nightmode'.

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'imagex-nightmode)

(defvar imagex-nightmode-test--magick
  (or (executable-find "magick")
      (executable-find "convert"))
  "Path to ImageMagick executable for tests.")

(defun imagex-nightmode-test--make-png (file color &optional size)
  "Create a solid COLOR PNG image at FILE with SIZE (default \"16x16\")."
  (unless imagex-nightmode-test--magick
    (ert-skip "ImageMagick (magick/convert) is not installed"))
  (let* ((sz (or size "16x16"))
         (exit-code (call-process imagex-nightmode-test--magick
                                  nil nil nil
                                  "-size" sz (format "xc:%s" color)
                                  (format "png:%s" file))))
    (unless (zerop exit-code)
      (error "Failed to generate test PNG (exit %s)" exit-code)))
  file)

(defun imagex-nightmode-test--sample-rgb (image)
  "Return (R G B) integer triple (0..255) of pixel (0,0) in IMAGE."
  (unless imagex-nightmode-test--magick
    (ert-skip "ImageMagick (magick/convert) is not installed"))
  (let* ((spec (cdr image))
         (data (plist-get spec :data))
         (file (plist-get spec :file))
         (tmp (make-temp-file "imagex-nm-sample-" nil ".png")))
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
                   (call-process imagex-nightmode-test--magick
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

(defvar image-types)

(defmacro imagex-nightmode-test--with-image-support (&rest body)
  "Run BODY with raster image types treated as available in batch mode."
  (declare (indent 0))
  `(let ((image-types '(png jpeg gif webp tiff bmp pbm xpm)))
     (cl-letf (((symbol-function 'image-type-available-p)
                (lambda (type)
                  (memq type image-types))))
       ,@body)))

(ert-deftest imagex-nightmode-test-detect-convert-command ()
  "ImageMagick command resolution finds a valid executable."
  (unless imagex-nightmode-test--magick
    (ert-skip "ImageMagick not installed"))
  (let ((cmd (imagex-nightmode--resolve-convert-command)))
    (should (stringp cmd))
    (should (executable-find cmd))))

(ert-deftest imagex-nightmode-test-all-color-modes ()
  "All 8 color modes transform images as expected."
  (imagex-nightmode-test--with-image-support
    (let ((tmp (make-temp-file "imagex-nm-white-" nil ".png")))
      (unwind-protect
          (progn
            (imagex-nightmode-test--make-png tmp "rgb(240,240,240)")
            (let ((orig (create-image tmp 'png nil :width 64 :scale 1.5 :ascent 'center)))
              ;; original: unchanged
              (let ((res (imagex-nightmode-transform-image orig 'original)))
                (should (equal res orig)))

              ;; dark: darker than original white
              (let* ((res (imagex-nightmode-transform-image orig 'dark 40))
                     (rgb (imagex-nightmode-test--sample-rgb res)))
                (should (< (nth 0 rgb) 200))
                (should (> (nth 0 rgb) 50))
                (should (eq (plist-get (cdr res) :imagex-nightmode) 'dark)))

              ;; sepia: warm tone (R > G > B) on midtone pixels
              (let ((sep-tmp (make-temp-file "imagex-nm-sepia-" nil ".png")))
                (unwind-protect
                    (progn
                      (imagex-nightmode-test--make-png sep-tmp "rgb(150,150,150)")
                      (let* ((sep-img (create-image sep-tmp 'png))
                             (res (imagex-nightmode-transform-image sep-img 'sepia 80))
                             (rgb (imagex-nightmode-test--sample-rgb res)))
                        (should (> (nth 0 rgb) (nth 1 rgb)))
                        (should (> (nth 1 rgb) (nth 2 rgb)))
                        (should (eq (plist-get (cdr res) :imagex-nightmode) 'sepia))))
                  (when (file-exists-p sep-tmp)
                    (delete-file sep-tmp))))

              ;; gray: R == G == B
              (let* ((res (imagex-nightmode-transform-image orig 'gray 20))
                     (rgb (imagex-nightmode-test--sample-rgb res)))
                (should (<= (abs (- (nth 0 rgb) (nth 1 rgb))) 2))
                (should (<= (abs (- (nth 1 rgb) (nth 2 rgb))) 2))
                (should (eq (plist-get (cdr res) :imagex-nightmode) 'gray)))

              ;; inverted: bright white becomes dark (< 40)
              (let* ((res (imagex-nightmode-transform-image orig 'inverted 0))
                     (rgb (imagex-nightmode-test--sample-rgb res)))
                (should (< (nth 0 rgb) 40))
                (should (< (nth 1 rgb) 40))
                (should (< (nth 2 rgb) 40))
                (should (eq (plist-get (cdr res) :imagex-nightmode) 'inverted)))

              ;; nightvision: bright white becomes dark
              (let* ((res (imagex-nightmode-transform-image orig 'nightvision 15))
                     (rgb (imagex-nightmode-test--sample-rgb res)))
                (should (< (nth 0 rgb) 60))
                (should (eq (plist-get (cdr res) :imagex-nightmode) 'nightvision)))

              ;; nightvision-gray: inverted grayscale
              (let* ((res (imagex-nightmode-transform-image orig 'nightvision-gray 10))
                     (rgb (imagex-nightmode-test--sample-rgb res)))
                (should (< (nth 0 rgb) 60))
                (should (<= (abs (- (nth 0 rgb) (nth 2 rgb))) 2))
                (should (eq (plist-get (cdr res) :imagex-nightmode) 'nightvision-gray)))

              ;; nightvision-red: red-shifted dark output
              (let ((mid-tmp (make-temp-file "imagex-nm-mid-" nil ".png")))
                (unwind-protect
                    (progn
                      (imagex-nightmode-test--make-png mid-tmp "rgb(80,80,80)")
                      (let* ((mid-img (create-image mid-tmp 'png))
                             (res (imagex-nightmode-transform-image mid-img 'nightvision-red 0))
                             (rgb (imagex-nightmode-test--sample-rgb res)))
                        (should (> (nth 0 rgb) (nth 1 rgb)))
                        (should (> (nth 0 rgb) (nth 2 rgb)))
                        (should (eq (plist-get (cdr res) :imagex-nightmode) 'nightvision-red))))
                  (when (file-exists-p mid-tmp)
                    (delete-file mid-tmp))))))
        (when (file-exists-p tmp)
          (delete-file tmp))))))

(ert-deftest imagex-nightmode-test-preserves-image-properties ()
  "Transformed image preserves display properties like :width, :scale, :ascent."
  (imagex-nightmode-test--with-image-support
    (let ((tmp (make-temp-file "imagex-nm-props-" nil ".png")))
      (unwind-protect
          (progn
            (imagex-nightmode-test--make-png tmp "white")
            (let* ((orig (create-image tmp 'png nil
                                       :width 120
                                       :height 80
                                       :scale 1.25
                                       :ascent 'center
                                       :margin '(4 . 4)
                                       :transform-smoothing t))
                   (res (imagex-nightmode-transform-image orig 'dark 30))
                   (spec (cdr res)))
              (should (equal (plist-get spec :width) 120))
              (should (equal (plist-get spec :height) 80))
              (should (equal (plist-get spec :scale) 1.25))
              (should (equal (plist-get spec :ascent) 'center))
              (should (equal (plist-get spec :margin) '(4 . 4)))
              (should (equal (plist-get spec :transform-smoothing) t))))
        (when (file-exists-p tmp)
          (delete-file tmp))))))

(ert-deftest imagex-nightmode-test-global-mode-auto-applies ()
  "Enabling `imagex-nightmode-global-mode' automatically darkens `create-image'."
  (imagex-nightmode-test--with-image-support
    (let ((tmp (make-temp-file "imagex-nm-global-" nil ".png"))
          (imagex-nightmode-image-color 'dark)
          (imagex-nightmode-dark-level 35)
          (imagex-nightmode-only-in-dark-theme nil))
      (unwind-protect
          (progn
            (imagex-nightmode-test--make-png tmp "white")
            (imagex-nightmode-clear-cache)
            (imagex-nightmode-global-mode 1)
            (should (advice-member-p #'imagex-nightmode--filter-create-image 'create-image))
            (let* ((img (create-image tmp 'png))
                   (rgb (imagex-nightmode-test--sample-rgb img)))
              (should (eq (plist-get (cdr img) :imagex-nightmode) 'dark))
              (should (< (nth 0 rgb) 200)))
            (imagex-nightmode-global-mode -1)
            (should-not (advice-member-p #'imagex-nightmode--filter-create-image 'create-image))
            (let* ((img (create-image tmp 'png))
                   (rgb (imagex-nightmode-test--sample-rgb img)))
              (should-not (plist-get (cdr img) :imagex-nightmode))
              (should (= (nth 0 rgb) 255))))
        (imagex-nightmode-global-mode -1)
        (when (file-exists-p tmp)
          (delete-file tmp))))))

(ert-deftest imagex-nightmode-test-buffer-local-mode ()
  "Buffer-local `imagex-nightmode-mode' only transforms images in enabled buffers."
  (imagex-nightmode-test--with-image-support
    (let ((tmp (make-temp-file "imagex-nm-local-" nil ".png"))
          (imagex-nightmode-image-color 'dark)
          (imagex-nightmode-only-in-dark-theme nil))
      (unwind-protect
          (progn
            (imagex-nightmode-test--make-png tmp "white")
            (imagex-nightmode-global-mode -1)
            (with-temp-buffer
              (imagex-nightmode-mode 1)
              (let ((img (create-image tmp 'png)))
                (should (eq (plist-get (cdr img) :imagex-nightmode) 'dark)))
              (with-temp-buffer
                (let ((img (create-image tmp 'png)))
                  (should-not (plist-get (cdr img) :imagex-nightmode))))
              (imagex-nightmode-mode -1))
            (should-not (advice-member-p #'imagex-nightmode--filter-create-image 'create-image)))
        (imagex-nightmode-global-mode -1)
        (when (file-exists-p tmp)
          (delete-file tmp))))))

(ert-deftest imagex-nightmode-test-excluded-modes-and-types ()
  "Excluded major modes and unsupported image types are not transformed."
  (imagex-nightmode-test--with-image-support
    (let ((tmp (make-temp-file "imagex-nm-excl-" nil ".png"))
          (imagex-nightmode-image-color 'dark)
          (imagex-nightmode-only-in-dark-theme nil)
          (imagex-nightmode-excluded-modes '(fundamental-mode)))
      (unwind-protect
          (progn
            (imagex-nightmode-test--make-png tmp "white")
            (imagex-nightmode-global-mode 1)
            (with-temp-buffer
              (fundamental-mode)
              (let ((img (create-image tmp 'png)))
                (should-not (plist-get (cdr img) :imagex-nightmode))))
            (let ((imagex-nightmode-excluded-modes nil)
                  (imagex-nightmode-supported-types '(jpeg)))
              (let ((img (create-image tmp 'png)))
                (should-not (plist-get (cdr img) :imagex-nightmode)))))
        (imagex-nightmode-global-mode -1)
        (when (file-exists-p tmp)
          (delete-file tmp))))))

(ert-deftest imagex-nightmode-test-cache-reuse ()
  "Repeated conversions of the same image hit the cache."
  (imagex-nightmode-test--with-image-support
    (let ((tmp (make-temp-file "imagex-nm-cache-" nil ".png"))
          (imagex-nightmode-enable-cache t))
      (unwind-protect
          (progn
            (imagex-nightmode-test--make-png tmp "white")
            (imagex-nightmode-clear-cache)
            (let ((orig (create-image tmp 'png)))
              (let ((first (imagex-nightmode-transform-image orig 'dark 30))
                    (count-before (hash-table-count imagex-nightmode--cache)))
                (should (= count-before 1))
                (let ((second (imagex-nightmode-transform-image orig 'dark 30)))
                  (should (equal (plist-get (cdr first) :data)
                                 (plist-get (cdr second) :data)))
                  (should (= (hash-table-count imagex-nightmode--cache) 1))))))
        (imagex-nightmode-clear-cache)
        (when (file-exists-p tmp)
          (delete-file tmp))))))

(ert-deftest imagex-nightmode-test-interactive-buffer-image-and-restore ()
  "Applying a filter to text-property and overlay images at point and restoring works."
  (imagex-nightmode-test--with-image-support
    (let ((tmp (make-temp-file "imagex-nm-buf-" nil ".png")))
      (unwind-protect
          (progn
            (imagex-nightmode-test--make-png tmp "white")
            ;; Text-property display image (e.g. insert-image / image-mode / eww)
            (with-temp-buffer
              (let ((orig (create-image tmp 'png)))
                (insert-image orig "img")
                (goto-char (point-min))
                (imagex-nightmode-dark-image 40)
                (let ((disp (get-text-property (point-min) 'display)))
                  (should (eq (plist-get (cdr disp) :imagex-nightmode) 'dark)))
                (imagex-nightmode-restore-image)
                (let ((disp (get-text-property (point-min) 'display)))
                  (should-not (plist-get (cdr disp) :imagex-nightmode)))))
            ;; Overlay display image (e.g. org-display-inline-images)
            (with-temp-buffer
              (insert "[[file:img.png]]")
              (let ((ov (make-overlay (point-min) (point-max)))
                    (orig (create-image tmp 'png)))
                (overlay-put ov 'display orig)
                (goto-char (point-min))
                (imagex-nightmode-sepia-image 80)
                (should (eq (plist-get (cdr (overlay-get ov 'display)) :imagex-nightmode) 'sepia))
                (imagex-nightmode-restore-image)
                (should-not (plist-get (cdr (overlay-get ov 'display)) :imagex-nightmode)))))
        (when (file-exists-p tmp)
          (delete-file tmp))))))

(provide 'imagex-nightmode-test)
;;; imagex-nightmode-test.el ends here
