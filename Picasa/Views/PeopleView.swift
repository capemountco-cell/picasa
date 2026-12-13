import SwiftData
import SwiftUI

struct PeopleView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Person.name) private var people: [Person]
    @State private var showNew = false
    @State private var newName = ""
    @State private var newRelation = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ScreenHeader(title: "People", subtitle: "Family and friends in your photos") {
                        Button { showNew = true } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                                .background(Circle().fill(Theme.rose))
                        }
                        .accessibilityLabel("Add person")
                    }
                    if people.isEmpty {
                        EmptyStateView(icon: "person.2", title: "Tag your family",
                                       message: "Open any photo and tap “Add person” — Picasa finds their face for the avatar.",
                                       actionTitle: "Add a person") { showNew = true }
                    } else {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 20) {
                            ForEach(people) { person in
                                NavigationLink(value: person) {
                                    VStack(spacing: 8) {
                                        PersonAvatar(person: person, size: 86)
                                        Text(person.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.inkText).lineLimit(1)
                                        Text(person.relation.isEmpty ? "\(person.photos.count) photos" : person.relation)
                                            .font(.system(size: 12)).foregroundStyle(Theme.mutedText).lineLimit(1)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                }
                .padding(.bottom, 20)
            }
            .background(Theme.cream.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Person.self) { PersonDetailView(person: $0) }
            .navigationDestination(for: PhotoItem.self) { PhotoDetailView(photo: $0) }
            .alert("Add person", isPresented: $showNew) {
                TextField("Name", text: $newName)
                TextField("Relation (e.g. Grandma)", text: $newRelation)
                Button("Add") {
                    let n = newName.trimmingCharacters(in: .whitespaces)
                    if !n.isEmpty {
                        context.insert(Person(name: n, relation: newRelation.trimmingCharacters(in: .whitespaces)))
                        try? context.save()
                    }
                    newName = ""
                    newRelation = ""
                }
                Button("Cancel", role: .cancel) { newName = ""; newRelation = "" }
            }
        }
    }
}

struct PersonDetailView: View {
    @Bindable var person: Person
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false
    @State private var choosingAvatar = false

    private var photos: [PhotoItem] { person.photos.sorted { $0.createdAt > $1.createdAt } }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Button { choosingAvatar = true } label: {
                    PersonAvatar(person: person, size: 120)
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "camera.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                                .background(Circle().fill(Theme.rose))
                        }
                }
                .buttonStyle(.plain)
                .disabled(photos.isEmpty)
                .accessibilityLabel("Change avatar")
                .padding(.top, 12)

                VStack(spacing: 0) {
                    TextField("Name", text: $person.name)
                        .font(Theme.title(22))
                        .multilineTextAlignment(.center)
                        .frame(minHeight: 44)
                    TextField("Relation (e.g. Grandma)", text: $person.relation)
                        .font(Theme.body(16))
                        .foregroundStyle(Theme.mutedText)
                        .multilineTextAlignment(.center)
                        .frame(minHeight: 44)
                }
                .padding(.horizontal, 40)
                .onSubmit { try? context.save() }

                Text("\(photos.count) photo\(photos.count == 1 ? "" : "s")")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)

                if photos.isEmpty {
                    Text("Open a photo and tap “Add person” to tag \(person.name.isEmpty ? "them" : person.name).")
                        .font(Theme.body(15)).foregroundStyle(Theme.mutedText).multilineTextAlignment(.center).padding(24)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 3), spacing: 3) {
                        ForEach(photos) { p in
                            NavigationLink(value: p) { PhotoCell(photo: p) }.buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 3)
                }
            }
            .padding(.bottom, 20)
        }
        .background(Theme.cream.ignoresSafeArea())
        .navigationTitle(person.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .destructive) { confirmDelete = true } label: { Image(systemName: "trash") }
                    .accessibilityLabel("Delete person")
            }
        }
        .onDisappear {
            for p in person.photos { p.touch() }
            try? context.save()
            CloudSync.shared.kick()
        }
        .confirmationDialog("Remove \(person.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Remove person", role: .destructive) {
                for p in person.photos { p.touch() }
                context.delete(person)
                try? context.save()
                CloudSync.shared.kick()
                dismiss()
            }
        } message: { Text("Photos stay in your library; only the tag is removed.") }
        .sheet(isPresented: $choosingAvatar) {
            AvatarChooserSheet(person: person)
        }
    }
}

/// Pick a face from this person's photos for their avatar.
struct AvatarChooserSheet: View {
    @Bindable var person: Person
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var faces: [UIImage] = []
    @State private var loading = true

    var body: some View {
        NavigationStack {
            ScrollView {
                if loading {
                    ProgressView().padding(40)
                } else if faces.isEmpty {
                    Text("No faces found in \(person.name)'s photos.").foregroundStyle(Theme.mutedText).padding(40)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 4), spacing: 14) {
                        ForEach(Array(faces.enumerated()), id: \.offset) { _, face in
                            Button {
                                if let file = try? ImageStore.shared.saveJPEG(face, quality: 0.85) {
                                    ImageStore.shared.delete(person.avatarFile)
                                    person.avatarFile = file
                                    try? context.save()
                                }
                                dismiss()
                            } label: {
                                Image(uiImage: face).resizable().scaledToFill()
                                    .frame(width: 70, height: 70).clipShape(Circle())
                            }
                        }
                    }
                    .padding(20)
                }
            }
            .navigationTitle("Choose a face")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .task {
            let files = person.photos.prefix(12).map(\.currentFile)
            faces = await Task.detached(priority: .userInitiated) { () -> [UIImage] in
                var out: [UIImage] = []
                for f in files {
                    guard let img = ImageStore.shared.thumbnail(for: f, maxPixel: 1400) else { continue }
                    for rect in FaceCropper.faces(in: img).prefix(6) {
                        if let c = FaceCropper.crop(img, face: rect, size: 220) { out.append(c) }
                    }
                }
                return out
            }.value
            loading = false
        }
    }
}

/// Tag people in a photo: choose existing people or add someone new.
struct PersonPickerSheet: View {
    @Bindable var photo: PhotoItem
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \Person.name) private var people: [Person]
    @State private var newName = ""
    @State private var newRelation = ""

    var body: some View {
        NavigationStack {
            List {
                Section("Someone new") {
                    TextField("Name", text: $newName).frame(minHeight: 44)
                    TextField("Relation (optional)", text: $newRelation).frame(minHeight: 44)
                    Button {
                        let n = newName.trimmingCharacters(in: .whitespaces)
                        guard !n.isEmpty else { return }
                        let person = Person(name: n, relation: newRelation.trimmingCharacters(in: .whitespaces))
                        context.insert(person)
                        LibraryService.tag(person, in: photo, context: context)
                        newName = ""
                        newRelation = ""
                    } label: { Label("Add to photo", systemImage: "person.crop.circle.badge.plus") }
                        .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if !people.isEmpty {
                    Section("Your people") {
                        ForEach(people) { person in
                            let tagged = photo.people.contains { $0.id == person.id }
                            Button {
                                if tagged { LibraryService.untag(person, in: photo, context: context) }
                                else { LibraryService.tag(person, in: photo, context: context) }
                            } label: {
                                HStack(spacing: 12) {
                                    PersonAvatar(person: person, size: 40)
                                    VStack(alignment: .leading) {
                                        Text(person.name).foregroundStyle(Theme.inkText)
                                        if !person.relation.isEmpty { Text(person.relation).font(.caption).foregroundStyle(Theme.mutedText) }
                                    }
                                    Spacer()
                                    Image(systemName: tagged ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 22))
                                        .foregroundStyle(tagged ? Theme.rose : Theme.mutedText)
                                }
                                .frame(minHeight: 44)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Who's in this photo?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
