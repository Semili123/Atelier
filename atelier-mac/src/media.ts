/** 头像与场景图处理：裁剪压缩为 dataURL，以及侧栏换头像的临时文件选择。 */
import { nowIso } from "./state.ts";
import { state, scheduleSave } from "./app-state.ts";
import { showToast } from "./app-render.ts";
import { render } from "./app-render.ts";

export async function fileToAvatar(file: File): Promise<string> {
  const url = URL.createObjectURL(file);
  try {
    const img = await new Promise<HTMLImageElement>((resolve, reject) => {
      const image = new Image();
      image.onload = () => resolve(image);
      image.onerror = () => reject(new Error("图片读取失败，请换一张试试"));
      image.src = url;
    });
    const min = Math.min(img.naturalWidth, img.naturalHeight);
    if (!min) throw new Error("图片尺寸无效");
    const size = 160;
    const canvas = document.createElement("canvas");
    canvas.width = size;
    canvas.height = size;
    const ctx = canvas.getContext("2d");
    if (!ctx) throw new Error("无法创建画布");
    const sx = (img.naturalWidth - min) / 2;
    const sy = (img.naturalHeight - min) / 2;
    ctx.drawImage(img, sx, sy, min, min, 0, 0, size, size);
    return canvas.toDataURL("image/jpeg", 0.86);
  } finally {
    URL.revokeObjectURL(url);
  }
}

export async function fileToSceneImage(file: File, maxSize = 1800): Promise<string> {
  const url = URL.createObjectURL(file);
  try {
    const img = await new Promise<HTMLImageElement>((resolve, reject) => {
      const image = new Image();
      image.onload = () => resolve(image);
      image.onerror = () => reject(new Error("图片读取失败"));
      image.src = url;
    });
    const scale = Math.min(1, maxSize / Math.max(img.naturalWidth, img.naturalHeight));
    const canvas = document.createElement("canvas");
    canvas.width = Math.max(1, Math.round(img.naturalWidth * scale));
    canvas.height = Math.max(1, Math.round(img.naturalHeight * scale));
    const ctx = canvas.getContext("2d");
    if (!ctx) throw new Error("无法处理图片");
    ctx.drawImage(img, 0, 0, canvas.width, canvas.height);
    return canvas.toDataURL("image/jpeg", 0.85);
  } finally {
    URL.revokeObjectURL(url);
  }
}

export function pickAvatarFor(charId: string): void {
  const input = document.createElement("input");
  input.type = "file";
  input.accept = "image/png,image/jpeg,image/webp,image/gif";
  input.dataset.avatarFor = charId;
  input.style.position = "fixed";
  input.style.left = "-9999px";
  input.style.opacity = "0";
  const cleanup = () => input.remove();
  input.addEventListener("change", () => {
    const file = input.files?.[0];
    if (!file) {
      cleanup();
      return;
    }
    void fileToAvatar(file)
      .then((dataUrl) => {
        const ch = state.characters.find((c) => c.id === charId);
        if (!ch) return;
        ch.avatarUrl = dataUrl;
        ch.updatedAt = nowIso();
        render();
        scheduleSave();
        showToast(`已更新「${ch.name}」的头像`);
      })
      .catch((error) => showToast(error instanceof Error ? error.message : "头像处理失败"))
      .finally(cleanup);
  });
  document.body.appendChild(input);
  input.click();
}
