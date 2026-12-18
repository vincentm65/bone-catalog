PACKAGES = ["canvas"]
GUI_SIZE = (720, 820)


def play(u):
    u.type("/canvas demo gallery panel")
    u.wait("Charts")
    u.snap("gallery in a narrow sidebar")
    if u.front == "gui":
        u.click("Data")
        u.wait("Revenue")
        u.snap("stats in a narrow sidebar")
        u.drive("resize", width=1400, height=820)
        u.wait("Latency")
        u.snap("stats after widening the window")
    else:
        u.type("/canvas close")
        u.wait_gone("Gallery")
        u.type("/canvas demo gallery popup")
        u.wait("esc close")
        u.keys("End")
        u.snap("bottom of the chart gallery")
