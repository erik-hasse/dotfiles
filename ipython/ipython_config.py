# IPython, including the kernels `ipy` starts.
c = get_config()  # noqa: F821 (IPython provides get_config to config files)

# Edits to imported modules take effect on the next cell without a restart.
c.InteractiveShellApp.extensions = ["autoreload"]
c.InteractiveShellApp.exec_lines = ["%autoreload 2"]

c.InlineBackend.figure_formats = {"png"}
c.InlineBackend.rc = {"figure.dpi": 100, "figure.figsize": (7, 4)}

c.TerminalInteractiveShell.editing_mode = "vi"
c.TerminalInteractiveShell.confirm_exit = False
