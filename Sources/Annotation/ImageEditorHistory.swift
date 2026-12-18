import CoreGraphics
import Foundation

/// Unified editor state snapshot combining raster base image, logical reference size, and vector annotations.
public struct ImageEditorSnapshot: Sendable {
    public let baseImage: CGImage
    public let referenceSize: CGSize
    public let document: AnnotationDocument

    public init(baseImage: CGImage, referenceSize: CGSize, document: AnnotationDocument) {
        self.baseImage = baseImage
        self.referenceSize = referenceSize
        self.document = document
    }
}

/// Manages combined undo/redo across both lightweight vector annotations and destructive pixel transforms
/// (crop, 90-degree rotation) while bounding memory usage for raster snapshots.
public struct ImageEditorHistory: Sendable {
    public let maxTransformSnapshots: Int

    public private(set) var currentBaseImage: CGImage
    public private(set) var currentReferenceSize: CGSize
    public private(set) var currentDocument: AnnotationDocument

    private var undoTransformStack: [ImageEditorSnapshot] = []
    private var redoTransformStack: [ImageEditorSnapshot] = []

    /// Tracks edit revisions relative to the last saved state so `isDirty` resets cleanly when undoing back.
    private var revision: Int = 0
    private var savedRevision: Int = 0
    private var revisionUndoStack: [Int] = []
    private var revisionRedoStack: [Int] = []
    private var nextRevisionID: Int = 1

    public init(
        baseImage: CGImage,
        referenceSize: CGSize,
        maxTransformSnapshots: Int = 15
    ) {
        self.currentBaseImage = baseImage
        self.currentReferenceSize = referenceSize
        self.currentDocument = AnnotationDocument()
        self.maxTransformSnapshots = max(1, maxTransformSnapshots)
    }

    public var canUndo: Bool {
        currentDocument.canUndo || !undoTransformStack.isEmpty
    }

    public var canRedo: Bool {
        currentDocument.canRedo || !redoTransformStack.isEmpty
    }

    public var isDirty: Bool {
        revision != savedRevision
    }

    public mutating func markSaved() {
        savedRevision = revision
    }

    /// Synchronizes an annotation document change triggered from `AnnotationCanvasView`.
    /// Tracks undo step increments so both single-step annotations and two-step smart replacements
    /// unwind cleanly back to `isDirty == false`.
    public mutating func recordAnnotationDocumentChange(_ updatedDocument: AnnotationDocument) {
        let oldUndoCount = currentDocument.undoCount
        let newUndoCount = updatedDocument.undoCount
        currentDocument = updatedDocument

        if newUndoCount > oldUndoCount {
            redoTransformStack.removeAll()
            revisionRedoStack.removeAll()
            let delta = newUndoCount - oldUndoCount
            for _ in 0..<delta {
                revisionUndoStack.append(revision)
                revision = allocateRevision()
            }
        }
    }

    /// Commits a raster transform (such as crop or 90-degree rotation).
    /// Before calling this, any existing annotations should already be composited into the source image
    /// that produced `newBaseImage`.
    public mutating func applyRasterTransform(newBaseImage: CGImage, newReferenceSize: CGSize) {
        let previous = ImageEditorSnapshot(
            baseImage: currentBaseImage,
            referenceSize: currentReferenceSize,
            document: currentDocument
        )
        undoTransformStack.append(previous)
        if undoTransformStack.count > maxTransformSnapshots {
            undoTransformStack.removeFirst(undoTransformStack.count - maxTransformSnapshots)
        }
        redoTransformStack.removeAll()

        currentBaseImage = newBaseImage
        currentReferenceSize = newReferenceSize
        currentDocument = AnnotationDocument()

        revisionUndoStack.append(revision)
        revision = allocateRevision()
        revisionRedoStack.removeAll()
    }

    /// Undoes either the latest vector annotation or, if none remain on the current image,
    /// restores the previous raster transform snapshot (including its pre-transform annotations).
    /// Returns `true` if the base image or reference size changed.
    @discardableResult
    public mutating func undo() -> Bool {
        if currentDocument.undo() != nil {
            popUndoRevision()
            return false
        }
        guard let previous = undoTransformStack.popLast() else {
            return false
        }
        let current = ImageEditorSnapshot(
            baseImage: currentBaseImage,
            referenceSize: currentReferenceSize,
            document: currentDocument
        )
        redoTransformStack.append(current)

        currentBaseImage = previous.baseImage
        currentReferenceSize = previous.referenceSize
        currentDocument = previous.document
        popUndoRevision()
        return true
    }

    /// Redoes either the next vector annotation or, if none remain, reapplies the next raster transform.
    /// Returns `true` if the base image or reference size changed.
    @discardableResult
    public mutating func redo() -> Bool {
        if currentDocument.redo() != nil {
            popRedoRevision()
            return false
        }
        guard let next = redoTransformStack.popLast() else {
            return false
        }
        let current = ImageEditorSnapshot(
            baseImage: currentBaseImage,
            referenceSize: currentReferenceSize,
            document: currentDocument
        )
        undoTransformStack.append(current)

        currentBaseImage = next.baseImage
        currentReferenceSize = next.referenceSize
        currentDocument = next.document
        popRedoRevision()
        return true
    }

    private mutating func allocateRevision() -> Int {
        defer { nextRevisionID += 1 }
        return nextRevisionID
    }

    private mutating func popUndoRevision() {
        if let prev = revisionUndoStack.popLast() {
            revisionRedoStack.append(revision)
            revision = prev
        }
    }

    private mutating func popRedoRevision() {
        if let next = revisionRedoStack.popLast() {
            revisionUndoStack.append(revision)
            revision = next
        }
    }
}
