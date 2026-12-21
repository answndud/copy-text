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

// Stands in for the system dictionary the app uses.
let dictionary: Set<String> = ["recognition", "known", "well"]
let isWord = { (w: String) in dictionary.contains(w.lowercased()) }

check("wrap hyphen inside a dictionary word is removed",
      LineJoiner.joined(stack([("the recog-", 500, 0), ("nition works", 300, 0)]), isWord: isWord),
      "the recognition works")

check("real hyphen is kept when the joined word is not in the dictionary",
      LineJoiner.joined(stack([("a well-", 500, 0), ("known fact", 300, 0)]), isWord: isWord),
      "a well-known fact")

check("hyphen is kept without a dictionary",
      LineJoiner.joined(stack([("the recog-", 500, 0), ("nition works", 300, 0)])),
      "the recog-nition works")

check("hyphen before a capital letter is kept",
      LineJoiner.joined(stack([("Claude-", 500, 0), ("Code", 300, 0)]), isWord: isWord),
      "Claude-Code")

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

// Two columns of running text with a title across both.
let twoColumns: [OCRLine] = [
    OCRLine(text: "제목이 두 단에 걸쳐 있는 아주 긴 한 줄짜리 문장입니다", minX: 0, minY: 0, maxX: 1000, maxY: 30),
    OCRLine(text: "왼쪽 단의 첫 번째 줄은 이렇게 길게", minX: 0, minY: 50, maxX: 480, maxY: 70),
    OCRLine(text: "오른쪽 단의 첫 번째 줄도 이렇게 길게", minX: 520, minY: 50, maxX: 1000, maxY: 70),
    OCRLine(text: "이어지고 왼쪽 단은 여기서 끝납니다.", minX: 0, minY: 78, maxX: 300, maxY: 98),
    OCRLine(text: "이어지고 오른쪽 단은 여기서 끝납니다.", minX: 520, minY: 78, maxX: 820, maxY: 98),
]
check("two text columns are read one after the other",
      LineJoiner.joined(twoColumns),
      "제목이 두 단에 걸쳐 있는 아주 긴 한 줄짜리 문장입니다\n왼쪽 단의 첫 번째 줄은 이렇게 길게 이어지고 왼쪽 단은 여기서 끝납니다.\n오른쪽 단의 첫 번째 줄도 이렇게 길게 이어지고 오른쪽 단은 여기서 끝납니다.")

check("table cells stay on their rows",
      LineJoiner.raw([
          OCRLine(text: "이름", minX: 0, minY: 0, maxX: 60, maxY: 20),
          OCRLine(text: "나이", minX: 300, minY: 0, maxX: 360, maxY: 20),
          OCRLine(text: "홍길동", minX: 0, minY: 30, maxX: 90, maxY: 50),
          OCRLine(text: "30", minX: 300, minY: 30, maxX: 330, maxY: 50),
      ]),
      "이름 나이\n홍길동 30")

// Text wrapped by character: every wrapped line runs to the right edge.
check("Korean word split across lines is rejoined in packed text",
      LineJoiner.joined(stack([("화면의 글자를 복", 500, 0), ("사하는 앱은 줄바꿈", 500, 0), ("을 그대로 남기는 경", 500, 0), ("우가 많습니다.", 200, 0)])),
      "화면의 글자를 복사하는 앱은 줄바꿈을 그대로 남기는 경우가 많습니다.")

check("packed line ending in a particle keeps the space",
      LineJoiner.joined(stack([("화면의 글자를", 500, 0), ("복사하는 앱이", 500, 0), ("줄바꿈을", 500, 0), ("남깁니다.", 200, 0)])),
      "화면의 글자를 복사하는 앱이 줄바꿈을 남깁니다.")

check("ragged text never glues Korean words",
      LineJoiner.joined(stack([("화면의 글자를 복사", 500, 0), ("하는 앱은 줄바꿈", 420, 0), ("그대로 남기는 경우", 460, 0), ("많습니다.", 200, 0)])),
      "화면의 글자를 복사 하는 앱은 줄바꿈 그대로 남기는 경우 많습니다.")

check("empty input", LineJoiner.joined([]), "")

if failures > 0 {
    print("\(failures) failed")
    exit(1)
}
print("all passed")
