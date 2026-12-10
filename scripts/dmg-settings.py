import os

app_path = defines.get("app", "Tally.app")
app_name = os.path.basename(app_path)

format = "UDZO"
size = None
files = [app_path]
symlinks = {"Applications": "/Applications"}
icon_locations = {
    app_name: (140, 120),
    "Applications": (420, 120),
}
window_rect = ((200, 200), (560, 280))
icon_size = 96
text_size = 13
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
