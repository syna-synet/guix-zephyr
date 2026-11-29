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

(define-module (zephyr build utils)
  #:use-module (ice-9 format)
  #:use-module (ice-9 ftw)
  #:use-module (srfi srfi-1)

  #:export (configure-args
	    find-zephyr-modules
	    zephyr-modules-cmake-argument))

;; Commentary:
;;
;; Builder-side code of the standard zephyr build procedure
;; This code is shared between guest and guix.
;; To avoid an explicit guest dependency on guix, do NOT refer to any guix
;; modules from this file.
;;
;; Code:

(define* (find-zephyr-modules directories)
  "Return the list of directories containing zephyr/module.yml found
under the given DIRECTORIES, recursively.  A directory that is itself a
module root (contains zephyr/module.yml) is reported as-is and is not
searched further, so that nested example modules (e.g. under a
module's tests/ or samples/ trees) are not picked up.  Return the empty
list if a directory is not accessible."
  (define (module-root? dir)
    (file-exists? (string-append dir "/zephyr/module.yml")))
  (define (prune? name)
    (member name '("." ".." ".git" ".svn" "CVS")))
  ;; Some Guile builds (e.g. bootstrap Guile) do not provide
  ;; `directory?', so derive it from `stat'.
  (define (dir? path)
    ;; S_IFDIR: the file-type field of the mode (mode >> 12) is 4.
    (and=> (false-if-exception (stat path))
           (lambda (st)
             (= 4 (quotient (stat:mode st) #o10000)))))
  (define (scan dir)
    (if (module-root? dir)
        (list dir)
        (let ((entries (scandir dir)))
          (if entries
              (append-map
               (lambda (entry)
                 (let ((path (string-append dir "/" entry)))
                   (if (and (not (prune? entry))
                            (dir? path))
                       (scan path)
                       '())))
               entries)
              '()))))
  (append-map scan
               (filter string? (or directories '()))))

(define (zephyr-modules-cmake-argument modules)
  (format #f "-DZEPHYR_MODULES='~{~a~^;~}'" modules))

(define* (configure-args #:key (configure-flags '())
			 board
			 (build-location "../build")
			 (source-location (getcwd))
			 build-type
			 inputs (out-of-source? #t))
  "Configure the given package."
  `(,(canonicalize-path source-location)
    ,@(if build-type
	  (list (string-append "-DCMAKE_BUILD_TYPE="
			       build-type))
	  '())
    ;; enable verbose output from builds
    "-DCMAKE_VERBOSE_MAKEFILE=ON"
    ;; The libc is selected by the toolchain (e.g. picolibc for the
    ;; Zephyr SDK 1.0.0 which ships no newlib).  Do not force it here.
    ,@(if board
	  (list (string-append "-DBOARD=" board))
	  '())
    ,(zephyr-modules-cmake-argument
      (find-zephyr-modules (map cdr inputs)))
    ,@configure-flags))
