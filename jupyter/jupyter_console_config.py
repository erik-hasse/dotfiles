# `jupyter console`, as `ipy` runs it beside Neovim.
import base64
import sys

c = get_config()  # noqa: F821 (Jupyter provides get_config to config files)


def show_png_kitty(data):
    """Draw a PNG from the kernel with the kitty graphics protocol (Orca and kitty support it)."""
    png = data.get("image/png")
    if png is None:
        return False
    payload = "".join(png.split())
    chunks = [payload[i : i + 4096] for i in range(0, len(payload), 4096)]
    out = sys.__stdout__
    for i, chunk in enumerate(chunks):
        head = "a=T,f=100," if i == 0 else ""
        more = 1 if i < len(chunks) - 1 else 0
        out.write(f"\033_G{head}m={more};{chunk}\033\\")
    out.write("\n")
    out.flush()
    return None


# Show cells that Neovim runs on the same kernel, with their output.
c.ZMQTerminalInteractiveShell.include_other_output = True
c.ZMQTerminalInteractiveShell.other_output_prefix = "nvim "
c.ZMQTerminalInteractiveShell.image_handler = "callable"
c.ZMQTerminalInteractiveShell.callable_image_handler = show_png_kitty
c.ZMQTerminalInteractiveShell.editing_mode = "vi"
# Its vi-mode label slices str(enum), which newer Pythons print differently ("[utM]").
c.ZMQTerminalInteractiveShell.prompt_includes_vi_mode = False
