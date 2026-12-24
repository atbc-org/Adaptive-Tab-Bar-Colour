/**
 * Builds a browser theme object for the given colour, scheme, and preferences.
 *
 * @see https://developer.mozilla.org/en-US/docs/Mozilla/Add-ons/WebExtensions/manifest.json/theme
 */
export function buildTheme(
	colour: Colour,
	scheme: Scheme,
	prefs: Prefs,
	homeColour: Colour,
): Theme {
	const lightDark = <T>(light: T, dark: T) =>
		scheme === "light" ? light : dark;
	const css = (value: number): string =>
		colour.brightness(lightDark(-1.5, 1) * value).toRGBA();

	const primaryColour = lightDark("#000000", "#ffffff");
	const selectedTabColour = colour.brightness(
		lightDark(-1.5, 1) * prefs.theme.tabSelected,
	);
	const secondaryColour = lightDark("#0000001c", "#ffffff1c");
	const accentColour = prefs.advanced.overwriteAccentColour
		? lightDark(
				prefs.advanced.accentColour_light,
				prefs.advanced.accentColour_dark,
			)
		: "AccentColor";

	return {
		// prettier-ignore
		colors: {
			button_background_active: css(prefs.theme.tabSelected),
			button_background_hover: secondaryColour,
			frame: css(prefs.theme.tabbar),
			frame_inactive: css(prefs.theme.tabbar),
			icons: primaryColour,
			icons_attention: accentColour,
			ntp_background: homeColour.toRGBA(),
			ntp_text: primaryColour,
			popup: css(prefs.theme.popup),
			popup_border: css(prefs.theme.popup + prefs.theme.popupBorder),
			popup_highlight: css(prefs.theme.tabSelected),
			popup_highlight_text: primaryColour,
			popup_text: primaryColour,
			sidebar: css(prefs.theme.sidebar),
			sidebar_border: css(prefs.theme.sidebar + prefs.theme.sidebarBorder),
			sidebar_highlight: accentColour,
			sidebar_text: primaryColour,
			tab_background_text: primaryColour,
			tab_line: css(prefs.theme.tabSelectedBorder + prefs.theme.tabSelected),
			tab_selected: selectedTabColour.toRGBA(),
			tab_text: selectedTabColour.contrastingText(),
			toolbar: css(prefs.theme.toolbar),
			toolbar_bottom_separator: css(prefs.theme.toolbarBorder + prefs.theme.toolbar),
			toolbar_field: css(prefs.theme.toolbarField),
			toolbar_field_border: css(prefs.theme.toolbarFieldBorder + prefs.theme.toolbarField),
			toolbar_field_border_focus: accentColour,
			toolbar_field_focus: css(prefs.theme.toolbarFieldOnFocus),
			toolbar_field_text: primaryColour,
			toolbar_text: primaryColour,
			toolbar_top_separator: prefs.theme.tabbarBorder === 0 ?
				"transparent" : css(prefs.theme.tabbarBorder + prefs.theme.tabbar + 5),
			toolbar_vertical_separator: secondaryColour,
		},
		properties: { color_scheme: "system", content_color_scheme: "system" },
	};
}

/** Applies the colour to the browser frame. */
export function setTheme(
	tab: Browser.tabs.Tab,
	meta: GetMetaResult,
	currentScheme: Scheme,
	prefs: Prefs,
	homeColour: Colour,
): SetThemeResult {
	const { colour, scheme, corrected } = meta.colour.contrastCorrection(
		currentScheme,
		!prefs.advanced.compatibilityMode && prefs.advanced.allowDarkLight,
		prefs.advanced.minContrast_light,
		prefs.advanced.minContrast_dark,
	);
	const theme = buildTheme(colour, scheme, prefs, homeColour);

	if (prefs.advanced.compatibilityMode) {
		if (tab.id) {
			void sendMessageToTab(tab.id, {
				header: "SET_THEME_COLOUR",
				colour: colour.brightness(prefs.theme.tabbar).toRGBA(),
			}).catch(() => {
				console.warn("Could not apply theme colour to tab:", tab.url);
			});
		}
	} else {
		void updateBrowserTheme(tab.windowId, theme);
	}

	return { scheme, corrected, theme };
}
