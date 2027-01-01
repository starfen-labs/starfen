// Opens one page as it is and takes a picture of it: `node e2e/peek.ts <path> <size> <folder> <name> [day]`.
import { origin, picture, scene } from "./scene.ts";

const [path = "", size = "desktop", folder = ".", name = "peek", sky = "night"] = process.argv.slice(2);
const { page, close } = await scene({ size: size as "desktop" | "tablet" | "phone", sky: sky as "night" | "day" });
await page.goto(`${origin}/${path}`);
await page.waitForTimeout(1200);
await picture(page, folder, name);
await close();
