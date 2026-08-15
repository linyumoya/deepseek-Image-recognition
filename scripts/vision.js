#!/usr/bin/env node
/**
 * 图片识别脚本 — 调用智谱 GLM-4V-Flash 视觉模型（OpenAI 兼容格式）。
 *
 * 用法:
 *   node vision.js <图片路径> [问题]                    识别单张图片
 *   node vision.js --url <图片链接> [问题]              识别网络图片
 *   node vision.js <a.png> <b.png> "对比两张图的区别"    多图对比（问题放最后）
 *   node vision.js --ocr <图片路径> [问题]              提取图片中的文字（OCR）
 *
 * 配置: 环境变量 ZHIPU_API_KEY（智谱开放平台 https://open.bigmodel.cn 获取）
 *
 * 依赖: 仅 Node.js 内置模块，无需 npm install。
 */

const fs = require("fs");
const path = require("path");
const https = require("https");
const http = require("http");

const BASE_URL = "https://open.bigmodel.cn/api/paas/v4";
const MODEL = "glm-4v-flash";        // 免费视觉模型；可改 glm-4.6v（付费，基本不限流）
const MAX_TOKENS = 1024;             // glm-4v-flash 上限 1024；glm-4.6v 可用 2048
const RETRY_TIMES = 5;               // 限流重试次数（间隔 3s 起递增）
const API_KEY = process.env.ZHIPU_API_KEY || "";

const MIME_MAP = { jpg: "jpeg", jpeg: "jpeg", png: "png", gif: "gif", webp: "webp", bmp: "bmp" };

const DEFAULT_PROMPT = "请用中文详细描述这张图片的内容：画面里有什么、文字内容、布局、颜色等，尽量完整。";
const OCR_PROMPT = "请识别并提取图片中的所有文字，逐行逐段输出，保持原有排版和顺序。只输出图片中的文字本身，不要添加任何解释或评论。";

function printHelp() {
  console.log(`用法:
  node vision.js <图片路径> [问题]                 识别单张图片
  node vision.js --url <图片链接> [问题]           识别网络图片
  node vision.js <a.png> <b.png> "对比..."         多图对比（问题放最后）
  node vision.js --ocr <图片路径> [问题]           提取图片中的文字`);
}

function parseArgs(argv) {
  const opts = { images: [], prompt: "", isUrl: false, ocr: false };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === "--url" && argv[i + 1]) {
      opts.isUrl = true;
      opts.images.push(argv[++i]);
    } else if (a === "--ocr") {
      opts.ocr = true;
    } else if (a === "--help" || a === "-h") {
      printHelp();
      process.exit(0);
    } else if (a.startsWith("--")) {
      // 忽略未知选项
    } else if (opts.isUrl && opts.images.length === 0) {
      opts.images.push(a);
    } else if (!opts.isUrl && fs.existsSync(path.resolve(a))) {
      opts.images.push(a);
    } else {
      opts.prompt = opts.prompt ? opts.prompt + " " + a : a;
    }
  }
  return opts;
}

function resolveImageUrl(source, isUrl) {
  if (isUrl) return source;
  const resolved = path.resolve(source);
  if (!fs.existsSync(resolved)) throw new Error(`文件不存在: ${resolved}`);
  const ext = path.extname(resolved).toLowerCase().replace(".", "");
  const data = fs.readFileSync(resolved);
  return `data:image/${MIME_MAP[ext] || "jpeg"};base64,${data.toString("base64")}`;
}

function request(payload) {
  const url = new URL(BASE_URL.replace(/\/?$/, "/") + "chat/completions");
  const body = JSON.stringify(payload);
  const transport = url.protocol === "https:" ? https : http;

  return new Promise((resolve, reject) => {
    const req = transport.request(url, {
      method: "POST",
      headers: {
        Authorization: `Bearer ${API_KEY}`,
        "Content-Type": "application/json",
        "Content-Length": Buffer.byteLength(body),
      },
    }, (res) => {
      let data = "";
      res.on("data", (c) => (data += c));
      res.on("end", () => {
        if (res.statusCode === 429) return reject(Object.assign(new Error("限流"), { retryable: true }));
        if (res.statusCode >= 500) return reject(Object.assign(new Error(`服务端错误 ${res.statusCode}`), { retryable: true }));
        if (res.statusCode >= 400) return reject(new Error(`API ${res.statusCode}: ${data.slice(0, 300)}`));
        try {
          resolve(JSON.parse(data)?.choices?.[0]?.message?.content || data);
        } catch {
          resolve(data);
        }
      });
    });
    req.on("error", (e) => reject(Object.assign(e, { retryable: true }))); // 网络错误可重试
    req.write(body);
    req.end();
  });
}

async function main() {
  if (!API_KEY) {
    console.error("缺少 ZHIPU_API_KEY 环境变量。");
    console.error("获取 Key: https://open.bigmodel.cn （智谱开放平台，GLM-4V-Flash 免费）");
    console.error('设置: PowerShell 里执行 $env:ZHIPU_API_KEY="你的key"');
    process.exit(1);
  }

  const opts = parseArgs(process.argv.slice(2));
  if (opts.images.length === 0) {
    console.error("错误：没有指定图片。用 --help 查看用法。");
    process.exit(1);
  }

  let prompt = opts.prompt;
  if (opts.ocr) {
    prompt = opts.prompt ? `${OCR_PROMPT}\n另外：${opts.prompt}` : OCR_PROMPT;
  } else if (!prompt) {
    prompt = DEFAULT_PROMPT;
  }

  const content = [];
  for (const img of opts.images) {
    try {
      const imageUrl = resolveImageUrl(img, opts.isUrl);
      content.push({ type: "image_url", image_url: { url: imageUrl } });
    } catch (err) {
      console.error(`跳过无效图片 ${img}: ${err.message}`);
    }
  }
  if (content.length === 0) {
    console.error("错误：没有可用的图片。");
    process.exit(1);
  }
  content.push({ type: "text", text: prompt });

  const payload = {
    model: MODEL,
    messages: [{ role: "user", content }],
    stream: false,
    max_tokens: MAX_TOKENS,
  };

  // 限流/网络错误重试：最多 RETRY_TIMES 次，间隔 3s 起递增
  for (let attempt = 1; ; attempt++) {
    try {
      const result = await request(payload);
      console.log(result);
      return;
    } catch (err) {
      if (err.retryable && attempt < RETRY_TIMES) {
        console.error(`限流或网络错误，${3 * attempt} 秒后重试（第 ${attempt}/${RETRY_TIMES} 次）...`);
        await new Promise((r) => setTimeout(r, 3000 * attempt));
        continue;
      }
      console.error("识图失败:", err.message);
      process.exit(1);
    }
  }
}

main();
