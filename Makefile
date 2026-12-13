EMACS ?= emacs

.PHONY: all compile test clean

all: compile test

compile:
	$(EMACS) --batch -L . \
	  --eval '(setq byte-compile-error-on-warn t)' \
	  -f batch-byte-compile imagex-nightmode.el

test:
	$(EMACS) --batch -L . -L test -l ert -l imagex-nightmode-test \
	  -f ert-run-tests-batch-and-exit

clean:
	rm -f *.elc test/*.elc
