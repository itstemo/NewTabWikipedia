import Foundation
let base = "https://upload.wikimedia.org/wikipedia/commons/"
for path in ["thumb/a/af/A%20map.svg/330px-A.png", "a/af/A%20map.svg"] {
    let file = MediaCredit.filePage(for: URL(string: base + path))
    precondition(file?.absoluteString == "https://commons.wikimedia.org/wiki/File:A%20map.svg")
}
for invalid in [base + "thumb/a/af/A.png", base + "x/y/z", "https://example.com/wikipedia/commons/a/af/A.png"] {
    precondition(MediaCredit.filePage(for: URL(string: invalid)) == nil)
}
print("Media source checks passed")
