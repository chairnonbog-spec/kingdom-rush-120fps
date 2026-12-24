#!/usr/bin/env python3
"""Kingdom Rush 1/2/3 - 120 FPS patch GUI (tkinter)."""
import os
import sys
import tkinter as tk
from tkinter import filedialog, messagebox, ttk

import kr120fps_patch as patcher

GAME_LABELS = [
    (1, "一代 Kingdom Rush"),
    (2, "二代 Frontiers"),
    (3, "三代 Origins"),
]

STATE_TEXT = {
    "original": ("● 未打补丁", "#b45309"),
    "patched": ("● 已打补丁", "#15803d"),
    "missing": ("✕ 路径无效（文件不存在）", "#b91c1c"),
    "unknown": ("✕ 无法识别的文件", "#b91c1c"),
    "error": ("✕ 读取失败", "#b91c1c"),
    "empty": ("○ 请选择游戏路径", "#6b7280"),
}


def _enable_dpi_awareness():
    if sys.platform != "win32":
        return 1.0
    try:
        import ctypes
        try:
            ctypes.windll.shcore.SetProcessDpiAwareness(1)
        except Exception:
            ctypes.windll.user32.SetProcessDPIAware()
        dpi = ctypes.windll.user32.GetDpiForSystem()
        return max(1.0, dpi / 96.0)
    except Exception:
        return 1.0


class PatchGUI:
    def __init__(self, root, scale=1.0, initial_exe=None):
        self.root = root
        self.scale = scale
        self.busy = False
        self.info = {"state": "empty", "detail": "", "backup": None}
        self.auto_paths = patcher.discover_games()
        self.gen_paths = {i: self.auto_paths.get(i, "") for i in (1, 2, 3)}
        self._loading = False

        root.title("Kingdom Rush 120 FPS 补丁工具 v%s" % patcher.VERSION)
        root.resizable(False, False)

        style = ttk.Style(root)
        try:
            style.theme_use("vista")
        except tk.TclError:
            pass
        base_font = ("Microsoft YaHei UI", 10)
        title_font = ("Microsoft YaHei UI", 11, "bold")
        status_font = ("Microsoft YaHei UI", 13, "bold")
        hint_font = ("Microsoft YaHei UI", 9)
        style.configure("TLabel", font=base_font)
        style.configure("TRadiobutton", font=base_font)
        style.configure("TButton", font=base_font, padding=(self.px(10), self.px(5)))
        style.configure("Action.TButton", font=("Microsoft YaHei UI", 11, "bold"),
                        padding=(self.px(12), self.px(9)))
        style.configure("Hint.TLabel", font=hint_font, foreground="#6b7280")

        outer = ttk.Frame(root, padding=self.px(18))
        outer.pack(fill="both", expand=True)
        outer.columnconfigure(0, weight=1)

        ttk.Label(outer, text="选择游戏版本", font=title_font).grid(row=0, column=0, sticky="w")
        gen_frame = ttk.Frame(outer)
        gen_frame.grid(row=1, column=0, sticky="w", pady=(self.px(4), self.px(14)))
        self.gen_var = tk.IntVar(value=1)
        for i, (value, label) in enumerate(GAME_LABELS):
            rb = ttk.Radiobutton(gen_frame, text=label, value=value,
                                 variable=self.gen_var, command=self.on_gen_change)
            rb.grid(row=0, column=i, padx=(0 if i == 0 else self.px(16), 0))

        ttk.Label(outer, text="游戏路径", font=title_font).grid(row=2, column=0, sticky="w")
        path_frame = ttk.Frame(outer)
        path_frame.grid(row=3, column=0, sticky="ew", pady=(self.px(5), 0))
        path_frame.columnconfigure(0, weight=1)
        self.path_var = tk.StringVar()
        self.path_entry = ttk.Entry(path_frame, textvariable=self.path_var, font=base_font)
        self.path_entry.grid(row=0, column=0, sticky="ew")
        self.browse_btn = ttk.Button(path_frame, text="浏览...", command=self.on_browse)
        self.browse_btn.grid(row=0, column=1, padx=(self.px(8), 0))
        self.hint_label = ttk.Label(outer, text="", style="Hint.TLabel")
        self.hint_label.grid(row=4, column=0, sticky="w", pady=(self.px(4), self.px(12)))

        status_box = ttk.LabelFrame(outer, text="补丁状态", padding=self.px(12))
        status_box.grid(row=5, column=0, sticky="ew")
        status_box.columnconfigure(0, weight=1)
        self.status_label = ttk.Label(status_box, text="", font=status_font)
        self.status_label.grid(row=0, column=0, sticky="w")
        self.detail_label = ttk.Label(status_box, text="", style="Hint.TLabel")
        self.detail_label.grid(row=1, column=0, sticky="w", pady=(self.px(5), 0))

        btn_frame = ttk.Frame(outer)
        btn_frame.grid(row=6, column=0, sticky="ew", pady=(self.px(14), 0))
        btn_frame.columnconfigure(0, weight=1)
        btn_frame.columnconfigure(1, weight=1)
        self.patch_btn = ttk.Button(btn_frame, text="打补丁", style="Action.TButton",
                                    command=self.on_patch, state="disabled")
        self.patch_btn.grid(row=0, column=0, sticky="ew", padx=(0, self.px(6)))
        self.restore_btn = ttk.Button(btn_frame, text="还原原版", style="Action.TButton",
                                      command=self.on_restore, state="disabled")
        self.restore_btn.grid(row=0, column=1, sticky="ew", padx=(self.px(6), 0))

        footer = ttk.Frame(outer)
        footer.grid(row=7, column=0, sticky="ew", pady=(self.px(10), 0))
        footer.columnconfigure(0, weight=1)
        ttk.Label(footer, text="提示：打补丁或还原前请先完全退出游戏。",
                  style="Hint.TLabel").grid(row=0, column=0, sticky="w")
        self.refresh_btn = ttk.Button(footer, text="刷新状态", command=self.refresh_state)
        self.refresh_btn.grid(row=0, column=1, sticky="e")

        self.path_var.trace_add("write", self._on_path_changed)

        if initial_exe:
            gen = self._guess_gen(initial_exe)
            self.gen_paths[gen] = initial_exe
            self._set_gen_path(gen, initial_exe)
        else:
            self._set_gen_path(1, self.gen_paths.get(1, ""))
        self.refresh_state()

        root.update_idletasks()
        w = max(self.px(720), root.winfo_reqwidth())
        h = root.winfo_reqheight()
        x = max(0, (root.winfo_screenwidth() - w) // 2)
        y = max(0, (root.winfo_screenheight() - h) // 2)
        root.geometry("%dx%d+%d+%d" % (w, h, x, y))

    def px(self, n):
        return int(round(n * self.scale))

    def _guess_gen(self, path):
        norm = os.path.normcase(os.path.abspath(path))
        for gen, p in self.auto_paths.items():
            if os.path.normcase(os.path.abspath(p)) == norm:
                return gen
        base = os.path.basename(path).lower()
        if "frontiers" in base:
            return 2
        if "origins" in base:
            return 3
        return 1

    def _set_gen_path(self, gen, path):
        self._loading = True
        self.gen_var.set(gen)
        self.path_var.set(path)
        self._loading = False

    def _on_path_changed(self, *_args):
        if self._loading or self.busy:
            return
        self.gen_paths[self.gen_var.get()] = self.path_var.get()
        self.refresh_state()

    def on_gen_change(self):
        if self.busy:
            return
        gen = self.gen_var.get()
        self._loading = True
        self.path_var.set(self.gen_paths.get(gen, ""))
        self._loading = False
        self.refresh_state()

    def on_browse(self):
        if self.busy:
            return
        cur = self.path_var.get().strip().strip('"')
        initialdir = None
        if cur and os.path.isdir(os.path.dirname(cur)):
            initialdir = os.path.dirname(cur)
        else:
            auto = self.auto_paths.get(self.gen_var.get(), "")
            if auto and os.path.isdir(os.path.dirname(auto)):
                initialdir = os.path.dirname(auto)
        path = filedialog.askopenfilename(
            parent=self.root,
            title="选择游戏 exe",
            initialdir=initialdir,
            filetypes=[("游戏程序 (*.exe)", "*.exe"), ("所有文件", "*.*")],
        )
        if path:
            path = os.path.normpath(path)
            self.gen_paths[self.gen_var.get()] = path
            self.path_var.set(path)
            self.refresh_state()

    def refresh_state(self):
        if self.busy:
            return
        exe = self.path_var.get().strip().strip('"')
        self.info = patcher.inspect_exe(exe) if exe else {
            "state": "empty", "detail": "", "backup": None}
        state = self.info["state"]

        gen = self.gen_var.get()
        auto = self.auto_paths.get(gen)
        if auto and exe and os.path.normcase(os.path.abspath(exe)) == os.path.normcase(os.path.abspath(auto)):
            hint = "已自动定位 Steam 安装路径中的该代游戏"
        elif auto:
            hint = "已自动检测到 Steam 安装位置，可点击“浏览...”重新选择"
        else:
            hint = "未在 Steam 库中自动找到该代游戏，请点击“浏览...”手动选择 exe"
        self.hint_label.configure(text=hint)

        text, color = STATE_TEXT.get(state, ("✕ 未知状态", "#b91c1c"))
        self.status_label.configure(text=text, foreground=color)

        if state == "original":
            detail = "游戏为原始版本，可点击“打补丁”应用 120 FPS 增强补丁（倍速/时停/计时器/战绩统计/高级设置）。"
        elif state == "patched":
            if self.info.get("backup"):
                detail = "120 FPS 增强补丁已生效，可点击“还原原版”恢复原始 exe。"
            else:
                detail = "120 FPS 增强补丁已生效，但未找到备份文件（.120fps.bak），还原可能失败。"
        elif state == "empty":
            detail = "请先选择游戏版本，并指定对应的游戏 exe 路径。"
        else:
            detail = "检测结果：%s" % (self.info.get("detail") or "无法读取")
        self.detail_label.configure(text=detail)

        self._set_button_state(self.patch_btn, state == "original")
        self._set_button_state(self.restore_btn, state == "patched")

    @staticmethod
    def _set_button_state(button, enabled):
        if enabled:
            button.state(["!disabled"])
        else:
            button.state(["disabled"])

    def _set_busy(self, busy):
        self.busy = busy
        for btn in (self.browse_btn, self.refresh_btn):
            self._set_button_state(btn, not busy)
        if busy:
            self._set_button_state(self.patch_btn, False)
            self._set_button_state(self.restore_btn, False)

    def on_patch(self):
        self._run_action("patch")

    def on_restore(self):
        self._run_action("restore")

    def _run_action(self, kind):
        if self.busy:
            return
        exe = self.path_var.get().strip().strip('"')
        if not exe:
            return
        self._set_busy(True)
        self.status_label.configure(text="处理中，请稍候...", foreground="#2563eb")
        self.root.update_idletasks()
        try:
            if kind == "patch":
                ok, msg = patcher.apply_patch(exe)
            else:
                ok, msg = patcher.restore_patch(exe)
        finally:
            self._set_busy(False)
        self.refresh_state()
        if ok:
            messagebox.showinfo("打补丁成功" if kind == "patch" else "还原成功",
                                msg, parent=self.root)
        else:
            messagebox.showerror("操作失败", msg, parent=self.root)


def main():
    scale = _enable_dpi_awareness()
    root = tk.Tk()
    if scale != 1.0:
        try:
            root.tk.call("tk", "scaling", 96.0 * scale / 72.0)
        except Exception:
            pass
    initial_exe = sys.argv[1] if len(sys.argv) > 1 else None
    PatchGUI(root, scale=scale, initial_exe=initial_exe)
    root.mainloop()


if __name__ == "__main__":
    main()
