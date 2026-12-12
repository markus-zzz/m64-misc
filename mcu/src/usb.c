/*
 * USB device setup on the new device stack (USB_DEVICE_STACK_NEXT).
 *
 * Composite device on zephyr_udc0 (OTG HS, internal full-speed PHY):
 *   - CDC ACM (cdc_acm_uart0 in the DTS): console + shell.
 *   - MSC: exports the raw "SD" disk (SDMMC1) to the host.
 *
 * Brought up from SYS_INIT so the console exists before main() and the
 * logging backend write to it, matching the old USB_DEVICE_INITIALIZE_AT_BOOT.
 *
 * NOTE: FatFs (mounted at /SD: by main.c) and the host can both access the SD
 * card while it is exported; avoid writing from both sides at once.
 */

#include <zephyr/device.h>
#include <zephyr/init.h>
#include <zephyr/kernel.h>
#include <zephyr/logging/log.h>
#include <zephyr/usb/class/usbd_msc.h>
#include <zephyr/usb/usbd.h>

LOG_MODULE_REGISTER(m64_usb, LOG_LEVEL_INF);

/* Same IDs the legacy stack used (Zephyr test VID/PID). Replace with real
 * IDs before shipping. */
#define M64_USB_VID 0x2FE3
#define M64_USB_PID 0x0100

#define M64_USB_MAX_POWER 125 /* bMaxPower in 2 mA units (250 mA) */

USBD_DEVICE_DEFINE(m64_usbd, DEVICE_DT_GET(DT_NODELABEL(zephyr_udc0)), M64_USB_VID, M64_USB_PID);

USBD_DESC_LANG_DEFINE(m64_lang);
USBD_DESC_MANUFACTURER_DEFINE(m64_mfr, "ModRetro");
USBD_DESC_PRODUCT_DEFINE(m64_product, "ModRetro M64");
USBD_DESC_SERIAL_NUMBER_DEFINE(m64_sn);

USBD_DESC_CONFIG_DEFINE(fs_cfg_desc, "FS Configuration");
USBD_DESC_CONFIG_DEFINE(hs_cfg_desc, "HS Configuration");

USBD_CONFIGURATION_DEFINE(m64_fs_config, 0, M64_USB_MAX_POWER, &fs_cfg_desc);
USBD_CONFIGURATION_DEFINE(m64_hs_config, 0, M64_USB_MAX_POWER, &hs_cfg_desc);

/* MSC LUN 0 -> disk "SD" (disk-name of the sdmmc1 node). */
USBD_DEFINE_MSC_LUN(sd, "SD", "ModRetro", "M64 SD", "1.00");

static int register_speed(struct usbd_context *ctx, enum usbd_speed speed) {
  struct usbd_config_node *cfg = (speed == USBD_SPEED_HS) ? &m64_hs_config : &m64_fs_config;
  int err;

  err = usbd_add_configuration(ctx, speed, cfg);
  if (err) {
    LOG_ERR("add configuration failed (%d)", err);
    return err;
  }

  /* Registers every enabled class instance (CDC ACM + MSC). */
  err = usbd_register_all_classes(ctx, speed, 1, NULL);
  if (err) {
    LOG_ERR("register classes failed (%d)", err);
    return err;
  }

  /* CDC ACM uses an Interface Association Descriptor. */
  return usbd_device_set_code_triple(ctx, speed, USB_BCC_MISCELLANEOUS, 0x02, 0x01);
}

static int m64_usb_init(void) {
  struct usbd_desc_node *descs[] = {&m64_lang, &m64_mfr, &m64_product, &m64_sn};
  int err;

  for (size_t i = 0; i < ARRAY_SIZE(descs); i++) {
    err = usbd_add_descriptor(&m64_usbd, descs[i]);
    if (err) {
      LOG_ERR("add descriptor %zu failed (%d)", i, err);
      return err;
    }
  }

  if (USBD_SUPPORTS_HIGH_SPEED && usbd_caps_speed(&m64_usbd) == USBD_SPEED_HS) {
    err = register_speed(&m64_usbd, USBD_SPEED_HS);
    if (err) {
      return err;
    }
  }

  err = register_speed(&m64_usbd, USBD_SPEED_FS);
  if (err) {
    return err;
  }

  err = usbd_init(&m64_usbd);
  if (err) {
    LOG_ERR("usbd_init failed (%d)", err);
    return err;
  }

  err = usbd_enable(&m64_usbd);
  if (err) {
    LOG_ERR("usbd_enable failed (%d)", err);
    return err;
  }

  return 0;
}

SYS_INIT(m64_usb_init, APPLICATION, CONFIG_APPLICATION_INIT_PRIORITY);
