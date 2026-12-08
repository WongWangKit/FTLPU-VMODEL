"""Local 4173 regression: use installed Edge and Python Playwright. No RTL writes."""
from playwright.sync_api import expect, sync_playwright


def check_default_fu_scale(page):
    page.locator(".atlas-list button").filter(has_text="东侧 MEM").click()
    flow = page.locator(".fu-overview-flow")
    zoom = page.locator(".drill-zoom span")
    for w, h in [(2560, 1440), (1280, 720), (1600, 980)]:
        page.set_viewport_size({"width": w, "height": h})
        page.wait_for_function("""() => {
            const f = document.querySelector('.fu-overview-flow');
            if (!f) return false;
            const r = f.getBoundingClientRect(), nodes = f.querySelectorAll('.react-flow__node');
            return nodes.length > 0 && [...nodes].every(n => {
                const b = n.getBoundingClientRect();
                return b.width && b.left >= r.left-1 && b.right <= r.right+1 && b.top >= r.top-1 && b.bottom <= r.bottom+1;
            });
        }""")
    # ResizeObserver may perform a second fit after the scrollbar settles.
    page.evaluate("""() => new Promise(resolve => {
        const pane=document.querySelector('.fu-overview-flow .react-flow__viewport');
        let last='', stable=0;
        function tick(){const v=pane.style.transform; stable=v===last?stable+1:0;
          last=v; if(stable>=6)resolve();else requestAnimationFrame(tick);}
        requestAnimationFrame(tick);
    })""")
    before = zoom.inner_text()
    flow.hover()
    page.mouse.wheel(0, 400)
    page.wait_for_function("document.querySelector('.custom-explorer-scroll').scrollTop > 0")
    expect(zoom).to_have_text(before)
    page.get_by_title("Zoom In", exact=True).click()
    expect(zoom).not_to_have_text(before)
    page.go_back()


def verify_editions(page):
    # If the scanner is down the published topology and pinned FU data still work.
    requested = []
    def block_api(route):
        requested.append(route.request.url)
        route.abort()
    page.route("**/api/**", block_api)
    verify(page)
    page.goto("http://127.0.0.1:4173/")
    reference = page.get_by_role("link", name="历史矢量图")
    expect(page.locator(".atlas-schematic")).to_be_visible()
    if reference.count():
        reference.click()
        expect(page.locator(".atlas-schematic")).to_be_visible()
        page.locator(".atlas-list button").filter(has_text="西侧 MEM").click()
        expect(page.locator(".atlas-schematic")).to_be_visible()
        expect(page.locator(".atlas-tools")).to_contain_text("历史矢量图")
    assert not requested, requested
    page.unroute("**/api/**", block_api)
    mutations = []
    page.on("request", lambda r: mutations.append(r.url) if r.method == "POST" else None)
    page.goto("http://127.0.0.1:4173/scan")
    page.get_by_role("button", name="重新扫描 RTL").click()
    expect(page.locator(".scan-modal")).to_be_visible()
    assert not mutations, mutations


def verify(page):
    page.goto("http://127.0.0.1:4173")
    top = page.locator(".atlas-schematic")
    expect(top).to_be_visible()
    pct = page.locator(".atlas-lens output")
    check_default_fu_scale(page)
    expect(top).to_be_visible()
    initial = pct.inner_text()
    page.get_by_role("button", name="放大连接图").click()
    expect(pct).not_to_have_text(initial)
    page.get_by_role("button", name="适配", exact=True).click()
    expect(pct).to_have_text(initial)
    for side, lane in (("西", "west"), ("中央", "central"), ("东", "east")):
        for fu in (["VXM"] if side == "中央" else ["MEM", "SXM", "MXM"]):
            page.locator(f'rect[aria-label^="打开：{fu} · {side} ·"]').click()
            scope = page.locator(".drilldown-workspace")
            expect(scope).to_have_attribute("data-block-id", f"physical:{lane}:{fu.lower()}")
            if fu == "MXM":
                page.get_by_title("Zoom In", exact=True).click()
                expect(scope.locator(".drill-zoom span")).to_have_text("125%")
            else:
                expect(scope.locator(f'[data-fu-overview="{fu.lower()}"]')).to_be_visible()
            expect(scope.get_by_text("RTL 实例 ↗", exact=True)).to_be_visible()
            page.go_back()
            expect(top).to_be_visible()

    page.locator(".atlas-list button").filter(has_text="FU 集群").click()
    expect(page.locator(".atlas-live .react-flow__node")).to_have_count(20)
    port = page.locator('[data-id="reference:fu-interface-2"]')
    port.click()
    port.locator(".interface-tooltip-open").click()
    expect(page.locator(".bus-detail-header")).to_be_visible()
    page.locator(".bus-detail-back").click()
    page.locator('[data-id="reference:frontend-3"]').click()
    expect(page.locator(".atlas-live")).to_contain_text("VXM Frontend")
    page.locator(".atlas-list button").filter(has_text="西侧 MEM").click()
    page.get_by_title("进入 G12", exact=True).last.click()
    expect(page.locator(".drill-current-title")).to_contain_text("Group[12]")
    page.get_by_title("Zoom In", exact=True).click()
    expect(page.locator(".drill-zoom span")).to_have_text("125%")


if __name__ == "__main__":
    with sync_playwright() as pw:
        browser = pw.chromium.launch(channel="msedge", headless=True)
        page = browser.new_page(viewport={"width": 1600, "height": 980})
        errors = []
        page.on("pageerror", lambda e: errors.append(str(e)))
        verify_editions(page)
        assert not errors, errors
        print("PASS: published/reference views without scan API, separate scan workspace, seven FU routes, graph zoom, interface, frontend, MEM group and browser Back")

