;;; Guix Zephyr --- Functional package management for ZephyrRTOS
;;; Copyright © 2023,2025 Mitchell Schmeisser <mitchellschmeisser@librem.one>
;;;
;;; This file is NOT part of GNU Guix.
;;;
;;; GNU Guix is free software; you can redistribute it and/or modify it
;;; under the terms of the GNU General Public License as published by
;;; the Free Software Foundation; either version 3 of the License, or (at
;;; your option) any later version.
;;;
;;; GNU Guix is distributed in the hope that it will be useful, but
;;; WITHOUT ANY WARRANTY; without even the implied warranty of
;;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;;; GNU General Public License for more details.
;;;
;;; You should have received a copy of the GNU General Public License
;;; along with GNU Guix.  If not, see <http://www.gnu.org/licenses/>.

(define-module (zephyr build zephyr-build-system)
  #:use-module ((guix build cmake-build-system) #:prefix cmake:)
  #:use-module (guix build utils)
  #:use-module (srfi srfi-1)
  #:use-module (srfi srfi-26)
  #:use-module (ice-9 match)
  #:use-module (zephyr build utils)

  #:export (%standard-phases
            zephyr-build))

;; Commentary:
;;
;; Builder-side code of the standard zephyr build procedure
;;
;; Code:

(define* (configure #:key (configure-flags '())
		    board
		    (build-location "../build")
		    build-type
		    inputs (out-of-source? #t)
		    #:allow-other-keys)
  "Configure the given package."
  (let* ((abs-srcdir (getcwd))
	 (srcdir     abs-srcdir))
    (format #t "source directory: ~s (relative from build: ~s)~%"
	    abs-srcdir srcdir)
    (when out-of-source?
      (mkdir build-location)
      (chdir build-location))
    (format #t "build directory: ~s~%" (getcwd))
    (setenv "XDG_CACHE_HOME" (getcwd))
    ;; The host tools of zephyr-sdk-arm-zephyr-eabi carry a static
    ;; PT_INTERP of '/tmp/.zl/ld.so' (see that package); point it at
    ;; the store glibc loader of this build.  XXX: global /tmp side
    ;; effect; revisit once the toolchain is built from source.
    (let* ((libc (assoc-ref inputs "libc"))
           (loader (and libc
                        (string-append libc
                                       "/lib/ld-linux-x86-64.so.2"))))
      (when (and loader (file-exists? loader))
        (let ((link "/tmp/.zl/ld.so"))
          (mkdir-p "/tmp/.zl")
          (when (or (not (file-exists? link))
                    (not (false-if-exception
                          (string=? (readlink link) loader))))
            (false-if-exception (delete-file link))
            (symlink loader link)))))
    ;; Zephyr's build scripts import python modules (yaml, jsonschema,
    ;; elftools, ...).  The bare interpreter found on PATH has no
    ;; PYTHONPATH, so build one from this build's 'python*' inputs
    ;; (3.11/3.12 site-packages layouts).
    (let* ((py-dirs
            (filter (lambda (i)
                      (and (pair? i)
                           (string? (car i))
                           (string-prefix? "python" (car i))))
                    inputs))
           (paths
            (append-map (lambda (i)
                          (let ((d (if (pair? (cdr i)) (cadr i) (cdr i))))
                            (filter file-exists?
                                    (list (string-append d
                                                         "/lib/python3.11/site-packages")
                                          (string-append d
                                                         "/lib/python3.12/site-packages")))))
                        py-dirs)))
      (when paths
        (setenv "PYTHONPATH" (string-join paths ":"))
        (format #t "PYTHONPATH: ~s~%" paths)))

    ;; Clear the host C/C++ include and library search paths.  The Guix
    ;; build environment exports CPATH/C_INCLUDE_PATH/... pointing at the
    ;; host glibc and other standard inputs; left in place, the ARM
    ;; cross-compiler resolves a plain `#include <...>` to a host header
    ;; (e.g. glibc's gnu/stubs.h) and fails.  Zephyr's toolchain setup
    ;; supplies all the includes the target build needs.
    (for-each (lambda (var)
               (setenv var ""))
              '("CPATH" "C_INCLUDE_PATH" "CPLUS_INCLUDE_PATH"
                "OBJC_INCLUDE_PATH" "LIBRARY_PATH"))

    (let ((args (configure-args #:configure-flags configure-flags
                                #:board board
                                #:build-location build-location
                                #:source-location srcdir
                                #:build-type build-type
                                ;; Do not scan the Zephyr base itself for
                                ;; modules: it contains example modules
                                ;; under tests/ that would pollute
                                ;; ZEPHYR_MODULES.
                                #:inputs (filter
                                           (lambda (i)
                                             (or (not (pair? i))
                                                 (not (string=? (car i)
                                                                "zephyr"))))
                                           inputs))))
      (format #t "running 'cmake' with arguments ~s~%" args)
      (apply invoke "cmake" args))))


(define* (install #:key bin-name outputs inputs
                  output-extensions
                  debug-extensions
                  #:allow-other-keys)
  (define (zephyr-copy dest ext)
    (let ((orig (string-append "zephyr/zephyr." ext)))
      (if (file-exists? orig)
          (copy-file orig (string-append dest "/" bin-name "." ext))
          (format #t "Skipping ~a. File does not exist!\n" orig))))

  (let* ((out (string-append (assoc-ref outputs "out") "/firmware"))
         (dbg (string-append (assoc-ref outputs "debug") "/share/zephyr")))
    (map mkdir-p (list out dbg))
    (map (cut zephyr-copy out <>) output-extensions)
    (map (cut zephyr-copy dbg <>) debug-extensions)
    (copy-file "zephyr/.config" (string-append dbg "/config"))))

(define %standard-phases
  (modify-phases cmake:%standard-phases
    (replace 'configure configure)
    (replace 'install install)))


(define* (zephyr-build #:key inputs (phases %standard-phases)
                       #:allow-other-keys #:rest args)
  (apply cmake:cmake-build
         #:inputs inputs #:phases phases args))
