// Homepage gives the card a static href. Follow the mirror shown by the widget.
(() => {
  function updateProfileLinks() {
    const card = document.getElementById("twitter-updates");
    if (!card) return;
    const source = Array.from(card.querySelectorAll(".service-block"))
      .find((block) => block.lastElementChild?.textContent === "RSS-bron");
    const host = source?.firstElementChild?.textContent.trim();
    if (!host || !/^[a-z0-9-]+(?:\.[a-z0-9-]+)+$/.test(host)) return;

    const profile = `https://${host}/thsottiaux/`;
    for (const link of card.querySelectorAll(".service-title a[href]")) {
      if (link.href !== profile) link.href = profile;
    }
  }

  new MutationObserver(updateProfileLinks).observe(document.body, {
    childList: true,
    characterData: true,
    subtree: true,
  });
  updateProfileLinks();
})();
