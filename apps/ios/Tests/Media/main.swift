import Foundation
let base = "https://upload.wikimedia.org/wikipedia/commons/"
for path in ["thumb/a/af/A%20map.svg/330px-A.png", "a/af/A%20map.svg"] {
    let file = MediaCredit.filePage(for: URL(string: base + path))
    precondition(file?.absoluteString == "https://commons.wikimedia.org/wiki/File:A%20map.svg")
}
for invalid in [base + "thumb/a/af/A.png", base + "x/y/z", "https://example.com/wikipedia/commons/a/af/A.png"] {
    precondition(MediaCredit.filePage(for: URL(string: invalid)) == nil)
}
let path = "/wikipedia/commons/thumb/0/00/Axolotl_ganz.jpg/330px-Axolotl_ganz.jpg?utm_source=en.wikipedia.org"
let cdn = "https://thumb.wikimedia.org"
precondition(MediaCredit.filePage(for: URL(string: cdn + path))?.absoluteString ==
             "https://commons.wikimedia.org/wiki/File:Axolotl_ganz.jpg")
for invalid in ["http://thumb.wikimedia.org" + path, cdn + ".example.com" + path, cdn + ":8443" + path,
                cdn + "/wikipedia/commons/0/00/Axolotl_ganz.jpg",
                cdn + path.replacingOccurrences(of: "/commons/", with: "/en/")] {
    precondition(MediaCredit.filePage(for: URL(string: invalid)) == nil)
}
print("Media source checks passed")
