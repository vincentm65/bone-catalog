"""fork: a chat with two answered questions. /fork opens the picker of messages to
fork from; the first row (the latest message) branches before it, and its text comes
back in the draft. The branch is sent again, then /fork 1 branches before the first
message. The scripted model answers each message with its own text."""

PACKAGES = ["fork"]
MODEL = 'return { content = "answer to " .. req.messages[#req.messages].content }'


def play(u):
    u.type("first question")
    u.wait("answer to first question")
    u.type("second question")
    u.wait("answer to second question")
    u.type("/fork")
    u.wait("#2  second question")
    u.snap("the fork picker, newest message first")
    if u.front == "gui":
        u.click("#2  second question")
    else:
        u.keys("Enter")
    u.wait("New branch before #2")
    u.snap("the branch, with the message back in the draft")
    u.keys("Enter")
    u.wait("answer to second question")
    u.type("/fork 1")
    u.wait("New branch before #1")
    u.snap("forked before the first message, its text in the draft")
