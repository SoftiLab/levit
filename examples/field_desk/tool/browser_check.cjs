// cspell:words swiftshader textbox filechooser EXIF
// Verify the release build in a fresh Chrome profile at a single origin.
const assert = require("node:assert/strict");
const { createServer } = require("node:http");
const fs = require("node:fs");
const path = require("node:path");
const { chromium } = require("playwright");
const root = path.resolve(__dirname, "../build/web");
const mime = {
  ".html": "text/html",
  ".js": "application/javascript",
  ".json": "application/json",
  ".wasm": "application/wasm",
  ".mjs": "application/javascript",
};
const server = createServer((req, res) => {
  const pathname = new URL(req.url, "http://localhost").pathname;
  const target = path.resolve(
    root,
    "." + (pathname === "/" ? "/index.html" : decodeURIComponent(pathname)),
  );
  if (
    !target.startsWith(root + path.sep) ||
    !fs.existsSync(target) ||
    !fs.statSync(target).isFile()
  )
    return res.writeHead(404).end();
  res.writeHead(200, {
    "Content-Type": mime[path.extname(target)] || "application/octet-stream",
  });
  fs.createReadStream(target).pipe(res);
});
(async () => {
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  const browser = await chromium.launch({
    channel: "chrome",
    args: ["--force-renderer-accessibility", "--enable-unsafe-swiftshader"],
  });
  try {
    const page = await browser.newPage({
      viewport: { width: 1280, height: 880 },
    });
    page.setDefaultTimeout(15000);
    const body = page.locator("body");
    async function accessible() {
      await page
        .locator("flt-semantics-placeholder")
        .first()
        .evaluate((e) =>
          e.dispatchEvent(new MouseEvent("click", { bubbles: true })),
        )
        .catch(() => {});
    }
    async function openOrder(name) {
      await page
        .getByRole("button", { name: new RegExp(name) })
        .first()
        .click();
    }
    async function input(label, value) {
      const field = page.getByRole("textbox", { name: new RegExp(label) });
      for (let attempt = 0; attempt < 4; attempt++) {
        await field.click();
        await field.press("ControlOrMeta+a");
        await field.press("Backspace");
        await field.pressSequentially(value, { delay: 15 });
        if ((await field.inputValue()) === value) return;
      }
      assert.equal(await field.inputValue(), value);
    }
    async function expectStoredText(label, value) {
      const field = page.getByRole("textbox", { name: new RegExp(label) });
      await field.click();
      // Flutter can replace the semantics input when focus moves. Resolve the
      // current input for each read instead of polling a detached element.
      const end = Date.now() + 10000;
      while (Date.now() < end) {
        if ((await field.inputValue()) === value) return;
        await field.click();
        await new Promise(resolve => setTimeout(resolve, 75));
      }
      assert.equal(await field.inputValue(), value, label);
    }
    async function importReport(contents, status) {
      const picker = page.waitForEvent("filechooser");
      await page.getByRole("button", { name: "Import report" }).click();
      await (
        await picker
      ).setFiles({
        name: "field-report.json",
        mimeType: "application/json",
        buffer: contents,
      });
      await page.waitForFunction(
        (text) =>
          [...document.querySelectorAll("[aria-label]")].some((e) =>
            e.getAttribute("aria-label")?.includes(text),
          ) || document.body.innerText.includes(text),
        status,
      );
    }
    try {
      await page.goto("http://127.0.0.1:" + server.address().port + "/");
      await accessible();
      await page.getByRole("textbox", { name: "Find work orders" }).waitFor();
      await page.context().setOffline(true);
      await openOrder("Inspect circulation pumps");
      await input("Inspection result", "Persisted inspection");
      await input("Private technician note", "field-private");
      const attachment = page.waitForEvent("filechooser");
      await page.getByRole("button", { name: "Add attachment" }).click();
      await (
        await attachment
      ).setFiles({
        name: "gauge.txt",
        mimeType: "text/plain",
        buffer: Buffer.from("pressure 23"),
      });
      await page.getByRole("group", { name: "gauge.txt" }).waitFor();
      const photos = page.waitForEvent("filechooser");
      await page.getByRole("button", { name: "Add photos" }).click();
      const samples = await page.evaluate(() => {
        const canvas = document.createElement("canvas");
        canvas.width = 8;
        canvas.height = 4;
        const png = canvas.toDataURL("image/png").split(",")[1];
        canvas.width = 60;
        canvas.height = 2400;
        return { png, jpeg: canvas.toDataURL("image/jpeg").split(",")[1] };
      });
      const portrait = Buffer.from(samples.jpeg, "base64");
      // EXIF orientation 6 rotates the stored portrait 90 degrees clockwise.
      const orientation = Buffer.from(
        "ffe1002245786966000049492a0008000000010012010300010000000600000000000000",
        "hex",
      );
      await (await photos).setFiles([
        { name: "valve.png", mimeType: "image/png", buffer: Buffer.from(samples.png, "base64") },
        { name: "seal.jpg", mimeType: "image/jpeg",
          buffer: Buffer.concat([portrait.subarray(0, 2), orientation, portrait.subarray(2)]) },
      ]);
      await page.getByRole("button", { name: /View seal.jpg/ }).waitFor();
      await page.getByRole("switch", { name: "Work order closed" }).click();
      await page.getByRole("button", { name: "Back", exact: true }).click();
      await openOrder("Check emergency lighting");
      await page.getByRole("button", { name: "Delete work order" }).click();
      await page.getByRole("button", { name: "Delete", exact: true }).click();
      await page.getByRole("textbox", { name: "Find work orders" }).waitFor();
      await page.context().setOffline(false);
      await page.reload();
      await accessible();
      await openOrder("Inspect circulation pumps");
      await expectStoredText("Inspection result", "Persisted inspection");
      await expectStoredText("Private technician note", "field-private");
      await page.getByRole("button", { name: /View valve.jpg/ }).click();
      await page.getByRole("button", { name: "Close", exact: true }).click();
      await page.getByRole("button", { name: "Back", exact: true }).click();
      await page.getByRole("textbox", { name: "Find work orders" }).waitFor();
      const snapshot = await body.ariaSnapshot();
      assert.ok(
        !snapshot.includes("Check emergency lighting") &&
          !snapshot.includes("Debug lab"),
      );
      await page.getByRole("tab", { name: "Reports" }).click();
      await page
        .getByRole("checkbox", { name: /Inspect circulation pumps/ })
        .click();
      await page.getByRole("button", { name: "Prepare report" }).click();
      const download = page.waitForEvent("download");
      await page.getByRole("button", { name: "Save report" }).click();
      const file = await download,
        contents = fs.readFileSync(await file.path());
      const report = JSON.parse(contents);
      assert.equal(report.orders[0].result, "Persisted inspection");
      assert.equal(report.orders[0].closed, true);
      assert.equal(
        report.orders[0].attachments[0].content,
        Buffer.from("pressure 23").toString("base64"),
      );
      const files = report.orders[0].attachments;
      assert.deepEqual(files.map(a => a.name), ["gauge.txt", "valve.jpg", "seal.jpg"]);
      const dimensions = [];
      for (const photo of files.slice(1)) {
        assert.equal(Buffer.from(photo.content, "base64").readUInt16BE(0), 0xffd8);
        dimensions.push(await page.evaluate(async (content) => {
          const bytes = Uint8Array.from(atob(content), char => char.charCodeAt(0));
          const image = await createImageBitmap(new Blob([bytes], { type: "image/jpeg" }));
          const size = [image.width, image.height];
          image.close();
          return size;
        }, photo.content));
      }
      assert.deepEqual(dimensions, [[8, 4], [2048, 51]]);
      assert.ok(!contents.toString().includes("field-private"));
      await importReport(contents, "1 already present");
      const original = report.orders[0];
      const incoming = (orders) =>
        Buffer.from(JSON.stringify({ ...report, orders }));
      await importReport(
        incoming([{ ...original, result: "Remote result" }]),
        "Conflicts: " + original.id,
      );
      await importReport(
        incoming([
          { ...original, id: "FD-9999", title: "Uncommitted import" },
          {},
        ]),
        "Import failed",
      );
      await page.getByRole("tab", { name: "Work orders" }).click();
      await openOrder("Inspect circulation pumps");
      await expectStoredText("Inspection result", "Persisted inspection");
      await page.getByRole("button", { name: "Back", exact: true }).click();
      await page.getByRole("textbox", { name: "Find work orders" }).waitFor();
      assert.ok(!(await body.ariaSnapshot()).includes("Uncommitted import"));
      console.log(
        "PASS release web · offline edits and private note survive reload · deleted seed stays deleted · optimized JPEG dimensions and orientation · attachment round trip · duplicates skipped · conflicts preserved · invalid file rejected atomically · debug lab absent",
      );
    } catch (e) {
      console.error(await body.ariaSnapshot());
      throw e;
    }
  } finally {
    await browser.close();
  }
})()
  .catch((e) => {
    console.error(e);
    process.exitCode = 1;
  })
  .finally(() => server.close());
