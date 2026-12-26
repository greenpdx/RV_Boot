import pya

lv = pya.LayoutView()
lv.load_layout("/tmp/rvboot_flow/project/runs/run/final/gds/RV_CHIP.gds", 0)
lv.load_layer_props("/pdk/ptm7/libs.tech/klayout/sub10_7nm.lyp")
lv.max_hier_levels = 20
lv.set_config("background-color", "#0b0e14")
lv.set_config("grid-visible", "false")
lv.set_config("text-visible", "false")

W = 84.996
H = 63.504

def shot(path, x1, y1, x2, y2, px):
    lv.zoom_box(pya.DBox(x1, y1, x2, y2))
    h = int(px * (y2 - y1) / (x2 - x1))
    lv.save_image(path, px, h)

shot("/tmp/rvboot_flow/render_web/full.png", -1, -1, W + 1, H + 1, 7680)
shot("/tmp/rvboot_flow/render_web/code_sram.png", 0, 0, 24, H, 2400)
shot("/tmp/rvboot_flow/render_web/core_logic.png", 26, 12, 60, 46, 2800)
shot("/tmp/rvboot_flow/render_web/pin_corner.png", 0, 0, 14, 10, 2400)
print("done")
