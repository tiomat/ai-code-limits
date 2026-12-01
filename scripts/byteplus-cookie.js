// Извлекает cookie сессии консоли BytePlus (включая HttpOnly) и сохраняет
// Cookie-заголовок для приложения AI Code Limits.
//
// ПОЧЕМУ НЕ document.cookie: консоль держит сессию в HttpOnly-cookie (`digest`),
// сниппет в консоли страницы их не видит. Нужен доступ уровня CDP/Playwright.
//
// КАК ЗАПУСТИТЬ: этот файл — готовый код для инструмента browse (execute),
// подключённого к вашему реальному Chrome с живой сессией BytePlus.
// Передайте содержимое между маркерами BEGIN/END в browse.execute({ code: … }).
// Перед запуском войдите на https://ai.byteplus.com в том же браузере.
//
// Скрипт пишет заголовок во временный файл (browse разрешает запись только в
// свои корни) и возвращает его путь. Затем перенесите файл в конфиг:
//
//   mkdir -p ~/.config/ai-code-limits && chmod 700 ~/.config/ai-code-limits
//   mv "<путь из вывода>" ~/.config/ai-code-limits/byteplus-cookie
//   chmod 600 ~/.config/ai-code-limits/byteplus-cookie
//
// Альтернатива без скрипта: DevTools → Network → любой запрос к
// console.byteplus.com → Request Headers → скопировать значение `Cookie:` целиком
// в тот же файл. В cookie обязан быть `csrfToken` — без него консоль отвечает
// InvalidCSRFToken.

// BEGIN browse.execute code
const dashboard = "https://ai.byteplus.com/ark/region:ap-southeast-1/subscription/coding-plan";
await page.goto(dashboard, { waitUntil: "domcontentloaded", timeout: 60000 });
await page.waitForTimeout(3000);

// context.cookies отдаёт и HttpOnly-cookie: и для консоли, и для страницы-дашборда.
const cookies = await context.cookies([
  "https://console.byteplus.com",
  "https://ai.byteplus.com",
]);
const csrf = cookies.find((c) => c.name.toLowerCase() === "csrftoken");
if (!csrf) {
  return { error: "No csrfToken cookie: sign in at ai.byteplus.com and re-run." };
}

// Проверяем сессию тем же вызовом, что и приложение (значения не выводим).
const probe = await page.evaluate(async (token) => {
  const res = await fetch(
    "https://console.byteplus.com/api/top/ark/ap-southeast-1/2024-01-01/GetCodingPlanUsage",
    {
      method: "POST",
      credentials: "include",
      headers: { "Content-Type": "application/json", "X-Csrf-Token": token },
      body: "{}",
    },
  );
  const json = await res.json().catch(() => null);
  const code = json?.ResponseMetadata?.Error?.Code;
  const quotas = json?.Result?.QuotaUsage;
  return { status: res.status, error: code ?? null, quotaCount: Array.isArray(quotas) ? quotas.length : 0 };
}, csrf.value);
if (probe.error) {
  return { error: "Console rejected the session. Sign in again at ai.byteplus.com and re-run.", probe };
}

const header = cookies.map((c) => `${c.name}=${c.value}`).join("; ");
const target = files.path("byteplus-cookie");
await files.write(target, header + "\n");
return { written: target, cookieCount: cookies.length, headerBytes: header.length, probe };
// END browse.execute code
