import Foundation

/// The page as a tree, so that what belongs together (a flight, a product, a paragraph) stays together.
public struct PageNode: Codable, Sendable, Equatable {
    public var text: String
    public var item: Int?          // its place among the things that can be pressed
    public var heading: Bool
    public var children: [PageNode]
    public init(_ text: String = "", item: Int? = nil, heading: Bool = false, _ children: [PageNode] = []) {
        self.text = text; self.item = item; self.heading = heading; self.children = children
    }
    /// Empty boxes and boxes around a single thing say nothing.
    public static func made(_ text: String, _ item: Int?, _ heading: Bool, _ children: [PageNode]) -> PageNode? {
        if text.isEmpty, item == nil {
            if children.isEmpty { return nil }
            if children.count == 1 { var c = children[0]; c.heading = c.heading || heading; return c }
        }
        return PageNode(text, item: item, heading: heading, children)
    }
}

/// A page kept as a file, for the checks only.
public struct PageCopy: Codable, Sendable {
    public let title: String, tree: PageNode, items: [PageItem]
    public init(title: String, tree: PageNode, items: [PageItem]) { self.title = title; self.tree = tree; self.items = items }
    public var view: PageView { PageView(title: title, items: items, tree: tree) }
}
