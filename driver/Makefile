ifneq ($(KERNELRELEASE),)
obj-m := r8152_ext.o
ifeq (TRUE, $(shell test $(VERSION) -lt 5 && echo "TRUE" || test $(VERSION) -eq 5 && test $(PATCHLEVEL) -lt 12 && echo "TRUE"))
ccflags-y += -DLINUX_VERSION_MAJOR=$(VERSION)
ccflags-y += -DLINUX_VERSION_PATCHLEVEL=$(PATCHLEVEL)
ccflags-y += -DLINUX_VERSION_SUBLEVEL=$(SUBLEVEL)
endif
endif
