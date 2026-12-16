### AnyKernel3 Ramdisk Mod Script
## osm0sis @ xda-developers
## Adapted for Redmi Turbo 5 Max / POCO X8 Pro Max (dash, MT6991, GKI android15-6.6, Boot Header v4)

### AnyKernel setup
# global properties
properties() { '
kernel.string=LaudaMod GKI Kernel (SukiSU-Ultra) for dash
do.devicecheck=1
do.modules=0
do.systemless=0
do.cleanup=1
do.cleanuponabort=0
device.name1=dash
device.name2=dash_eea
device.name3=dash_global
supported.versions=15-17
supported.patchlevels=
supported.vendorpatchlevels=
'; } # end properties


### AnyKernel install
## boot shell variables
# dash uses Boot Header v4 GKI layout: boot_{a,b} contains ONLY Image.lz4 (no ramdisk, no dtb).
# init_boot holds generic ramdisk; vendor_boot holds vendor/recovery ramdisk + DTB.
BLOCK=boot;
IS_SLOT_DEVICE=1;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=auto;

# import functions/variables and setup patching - see for reference (DO NOT REMOVE)
. tools/ak3-core.sh;

# boot install (GKI split_boot + flash_boot: replaces kernel binary only, never touches ramdisk/vbmeta/super)
split_boot;

if [ -f "$SPLITIMG/ramdisk.cpio" ]; then
  ui_print "Warning: unexpected ramdisk found in boot partition; preserving it via write_boot...";
  unpack_ramdisk;
  write_boot;
else
  flash_boot;
fi;
## end boot install
