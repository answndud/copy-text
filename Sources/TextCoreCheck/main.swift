import Foundation
import TextCore

// Builds lines stacked top to bottom: each entry is (text, right edge, extra gap before it).
func stack(_ specs: [(String, Double, Double)], height: Double = 20, spacing: Double = 8) -> [OCRLine] {
    var y = 0.0
    var lines: [OCRLine] = []
    for (text, right, extraGap) in specs {
        y += extraGap
        lines.append(OCRLine(text: text, minX: 0, minY: y, maxX: right, maxY: y + height))
        y += height + spacing
    }
    return lines
}

var failures = 0
func check(_ name: String, _ got: String, _ want: String) {
    if got == want {
        print("ok   \(name)")
    } else {
        failures += 1
        print("FAIL \(name)\n  got:  \(got.debugDescription)\n  want: \(want.debugDescription)")
    }
}

check("wrapped Korean sentence is joined",
      LineJoiner.joined(stack([("화면의 텍스트를 복사해서", 500, 0), ("붙여넣을 수 있습니다.", 300, 0)])),
      "화면의 텍스트를 복사해서 붙여넣을 수 있습니다.")

check("paragraph gap keeps a break",
      LineJoiner.joined(stack([("첫 문단의 첫 줄이고", 500, 0), ("첫 문단 끝", 500, 0), ("둘째 문단", 500, 30)])),
      "첫 문단의 첫 줄이고 첫 문단 끝\n둘째 문단")

check("short line ending a sentence keeps a break",
      LineJoiner.joined(stack([("This is a long line that wraps", 500, 0), ("to the end.", 150, 0), ("Next paragraph here", 500, 0)])),
      "This is a long line that wraps to the end.\nNext paragraph here")

check("full-width line ending with a period is still joined",
      LineJoiner.joined(stack([("One sentence ends here. Another", 500, 0), ("starts on this line.", 300, 0)])),
      "One sentence ends here. Another starts on this line.")

check("hyphenated English word is rejoined",
      LineJoiner.joined(stack([("the recog-", 500, 0), ("nition works", 300, 0)])),
      "the recognition works")

check("hyphen before a capital letter is kept",
      LineJoiner.joined(stack([("Claude-", 500, 0), ("Code", 300, 0)])),
      "Claude- Code")

check("list items stay on their own lines",
      LineJoiner.joined(stack([("할 일:", 100, 0), ("• 첫 번째 항목은 길어서", 500, 0), ("다음 줄로 넘어감", 300, 0), ("• 두 번째 항목", 300, 0), ("1. 번호 항목", 300, 0)])),
      "할 일:\n• 첫 번째 항목은 길어서 다음 줄로 넘어감\n• 두 번째 항목\n1. 번호 항목")

check("heading followed by body text",
      LineJoiner.joined([
          OCRLine(text: "제목", minX: 0, minY: 0, maxX: 100, maxY: 40),
          OCRLine(text: "본문 첫 줄", minX: 0, minY: 46, maxX: 500, maxY: 66),
          OCRLine(text: "본문 둘째 줄", minX: 0, minY: 74, maxX: 300, maxY: 94),
      ]),
      "제목\n본문 첫 줄 본문 둘째 줄")

check("boxes on the same row are merged left to right",
      LineJoiner.raw([
          OCRLine(text: "오른쪽", minX: 300, minY: 1, maxX: 400, maxY: 21),
          OCRLine(text: "왼쪽", minX: 0, minY: 0, maxX: 100, maxY: 20),
          OCRLine(text: "다음 줄", minX: 0, minY: 30, maxX: 100, maxY: 50),
      ]),
      "왼쪽 오른쪽\n다음 줄")

check("extra spaces are collapsed",
      LineJoiner.joined(stack([("a   b", 500, 0)])),
      "a b")

// Boxes measured from a real Vision result: uneven heights, paragraph spacing only slightly wider than line spacing.
check("real Vision boxes: paragraph spacing is detected",
      LineJoiner.joined([
          OCRLine(text: "화면의 텍스트를 복사하는 앱은 문장이 여러 줄에 걸쳐 있을 때 줄바꿈을", minX: 59, minY: 45, maxX: 1266, maxY: 89),
          OCRLine(text: "그대로 남겨서 붙여넣으면 문장이 끊겨 보이는 문제가 있습니다.", minX: 58, minY: 105, maxX: 1143, maxY: 163),
          OCRLine(text: "이 문단은 두 번째 문단입니다. Vision recognizes English words like", minX: 61, minY: 190, maxX: 1260, maxY: 244),
          OCRLine(text: "information and accuracy together with Korean text.", minX: 57, minY: 256, maxX: 1042, maxY: 299),
          OCRLine(text: "• 첫 번째 목록 항목", minX: 57, minY: 429, maxX: 385, maxY: 472),
      ]),
      "화면의 텍스트를 복사하는 앱은 문장이 여러 줄에 걸쳐 있을 때 줄바꿈을 그대로 남겨서 붙여넣으면 문장이 끊겨 보이는 문제가 있습니다.\n이 문단은 두 번째 문단입니다. Vision recognizes English words like information and accuracy together with Korean text.\n• 첫 번째 목록 항목")

check("two lines with normal spacing are joined",
      LineJoiner.joined(stack([("첫 줄", 500, 0), ("둘째 줄", 300, 0)])),
      "첫 줄 둘째 줄")

check("empty input", LineJoiner.joined([]), "")

if failures > 0 {
    print("\(failures) failed")
    exit(1)
}
print("all passed")
