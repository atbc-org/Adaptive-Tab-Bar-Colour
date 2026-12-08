import { describe, expect, test } from "bun:test";

import Colour from "../src/utils/colour";
import { buildTheme } from "../src/utils/theme";

describe("contrastingText", () => {
	test.each([
		["white", 255, "#000000"],
		["light grey", 220, "#000000"],
		["dark grey", 40, "#ffffff"],
		["black", 0, "#ffffff"],
	])(
		"picks readable text for %s selected tabs",
		(_name, channel, expected) => {
			const selectedTab = new Colour().rgba(channel, channel, channel, 1);
			expect(selectedTab.contrastingText()).toBe(expected);
		},
	);

	test("covers a light tab bar with a darkened selected tab", () => {
		const tabBar = new Colour().rgba(255, 255, 255, 1);
		const selectedTab = tabBar.brightness(-150);
		expect(selectedTab.toRGB()).toBe("rgb(0, 0, 0)");
		expect(selectedTab.contrastingText()).toBe("#ffffff");
	});
});

describe("buildTheme", () => {
	test("keeps active tab text readable when the selected tab is inverted", () => {
		const prefs = {
			theme: { tabSelected: 100 },
			advanced: { overwriteAccentColour: false },
		} as unknown as Prefs;
		const white = new Colour().rgba(255, 255, 255, 1);
		const black = new Colour().rgba(0, 0, 0, 1);

		const lightScheme = buildTheme(white, "light", prefs, white);
		expect(lightScheme.colors.tab_selected).toBe("rgba(0, 0, 0, 1)");
		expect(lightScheme.colors.tab_text).toBe("#ffffff");

		const darkScheme = buildTheme(black, "dark", prefs, white);
		expect(darkScheme.colors.tab_selected).toBe("rgba(255, 255, 255, 1)");
		expect(darkScheme.colors.tab_text).toBe("#000000");
	});
});
