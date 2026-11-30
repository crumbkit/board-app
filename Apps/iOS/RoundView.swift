// A round: the answers and decisions an agent asks the owner to sign at once.
// It follows the signed-off round design: each line shows whole, escaped
// exactly as the statement shows it, and the board, path, digest, question's
// path and any other field behind Details. Only the label that starts a line is
// bold, because the phone cannot tell a later label Board wrote from one an
// agent typed in its text. There is no reply field, because a round has no
// thread. On a normal iPhone and the open Duo in portrait, Refuse and Sign sit
// in a bar at the bottom and Raw in the navigation bar. On the Duo's outer
// display, and beside the inbox on the open Duo in landscape, a side strip
// holds Back, Sign, Raw and Refuse. Half folded, the lines sit above the fold
// and the buttons below it. The sign button names the device's biometry.
// An action that shows a record or text, such as a plan approval, opens here
// too, with its content card in place of the lines and Approve for Sign.
import Requests
import SSHSig
import SwiftUI

struct RoundView: View {
  let request: Request
  let requests: PhoneRequests
  /// Closes the round from the side strip beside the inbox. Nil when the
  /// round is pushed onto the inbox's stack.
  var back: (() -> Void)?
  @State private var signing = Fixture.sheet == "sign"
  @State private var refusing: Request?
  @State private var failure: String?
  @State private var halfOpen = false
  @Environment(\.horizontalSizeClass) private var sizeClass
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    let canSign =
      request.isSignable && requests.thread(for: request).isApprovable(request) && !answering
    GeometryReader { geometry in
      // The Duo's outer display is compact like an iPhone but wider and
      // shorter, so its controls move into a strip on the right edge.
      let outer = sizeClass == .compact && geometry.size.height < geometry.size.width * 1.5
      if back != nil || outer {
        HStack(spacing: 0) {
          lines(notes: false)
          Divider()
          strip(canSign: canSign)
        }
        .background(Palette.ground)
        .background { if back == nil { SwipeBack() } }
        .toolbar(.hidden, for: .navigationBar)
      } else if sizeClass == .regular && halfOpen {
        tabletop(geometry, canSign: canSign)
          .background(SwipeBack())
          .toolbar(.hidden, for: .navigationBar)
      } else {
        lines(notes: true)
          .safeAreaInset(edge: .bottom, spacing: 0) { bar(canSign: canSign) }
          .navigationTitle(request.heading)
          .navigationBarTitleDisplayMode(.inline)
          // The mockup's "‹ Inbox" and "✍︎ Raw". A toolbar shows a Label's
          // icon alone, so each button draws its symbol and word itself.
          // Hiding the system back button turns off the edge swipe, which
          // SwipeBack turns on again.
          .navigationBarBackButtonHidden(true)
          .background(SwipeBack())
          .toolbar {
            ToolbarItem(placement: .topBarLeading) {
              Button(action: { dismiss() }) { titled("Inbox", "chevron.left") }
                .accessibilityLabel("Inbox")
            }
            ToolbarItem(placement: .topBarTrailing) {
              Button(action: { signing = true }) { titled("Raw", "signature") }
                .accessibilityLabel("Raw")
            }
          }
      }
    }
    .background(HingeReader(halfOpen: $halfOpen))
    .sheet(isPresented: $signing) { WhatYouSign(request: request) }
    .refuseAlert($refusing, requests: requests)
    .alert(
      "Board could not send your answer", isPresented: .constant(failure != nil),
      actions: { Button("OK") { failure = nil } }, message: { Text(failure ?? "") })
  }

  /// A bar button's symbol and word as one text. The iOS 26 bar draws only
  /// the icon of a label that holds an image view, so the symbol is inlined.
  private func titled(_ title: String, _ symbol: String) -> some View {
    Text("\(Image(systemName: symbol)) \(title)")
  }

  // MARK: Lines

  /// The plugin and board over the round's name, then each item's card. With
  /// `notes`, the introduction comes first and what signing covers last. An
  /// action that shows a record or text shows its content card and note.
  private func lines(notes: Bool) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        if !request.isRound {
          Changes(request: request, latest: true, shared: requests.shared)
        } else if let round = request.round {
          if notes { note(round.intro) }
          ForEach(Array(round.items.enumerated()), id: \.offset) { _, item in
            ItemCard(item: item)
          }
          note(
            "Signing covers this list and no other. If an answer, its question or a record it names changes, Board stops counting that answer and an agent asks you again."
          )
        } else {
          unreadable
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 14)
    }
    .defaultScrollAnchor(.top)
    .background(Palette.ground)
    .safeAreaInset(edge: .top, spacing: 0) { ThreadHeader(request: request, versions: 1) }
  }

  /// What the screen shows when the round's record is not a list of items
  /// that each hold a line. Sign stays off; Raw still shows the statement.
  private var unreadable: some View {
    VStack(alignment: .leading, spacing: 8) {
      Label {
        Text("Board.app cannot read this round's lines.")
      } icon: {
        Image(systemName: "exclamationmark.triangle")
      }
      .font(.system(size: 17, weight: .semibold))
      .foregroundStyle(.orange)
      Text(
        "The request does not hold a list of answers with a line each, so Board.app cannot show what you would sign. Refuse it, and ask the agent to run \(Text("board changes round").font(.system(size: 15).monospaced())) again. Raw shows the exact statement."
      )
      .font(.system(size: 16))
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Palette.row, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
  }

  private func note(_ text: String) -> some View {
    Text(text).font(.footnote).foregroundStyle(Palette.secondary).padding(.horizontal, 4)
  }

  // MARK: Actions

  /// Refuse, and Sign filling the rest of the bar.
  private func bar(canSign: Bool) -> some View {
    HStack(spacing: 10) {
      refuseButton
      signButton.disabled(!canSign)
    }
    .padding(.horizontal, 14)
    .padding(.top, 12)
    .padding(.bottom, 8)
    .background(Palette.ground)
  }

  /// Back and Sign at the top of the strip, Raw and Refuse at the bottom.
  private func strip(canSign: Bool) -> some View {
    VStack(spacing: 18) {
      RoundButton(title: "Back", symbol: "chevron.left", size: 48, labelled: true) {
        if let back { back() } else { dismiss() }
      }
      RoundButton(
        title: verb, symbol: symbol, size: 56, prominent: true, labelled: true, action: sign
      )
      .accessibilityLabel(Round.buttonTitle(verb, PhoneKey.biometry))
      .disabled(!canSign)
      Spacer()
      RoundButton(title: "Raw", symbol: "signature", size: 48, labelled: true) { signing = true }
      RoundButton(title: "Refuse", symbol: "xmark", size: 48, labelled: true) {
        refusing = request
      }
      .disabled(answering)
    }
    .padding(.top, 16)
    .padding(.bottom, 20)
    .frame(width: 84)
  }

  /// The lines above the fold, and below it what signing covers, then
  /// Refuse, Raw and Sign. The fold is the middle of the whole screen, as the
  /// inbox's tabletop layout finds it.
  private func tabletop(_ geometry: GeometryProxy, canSign: Bool) -> some View {
    let insets = geometry.safeAreaInsets
    let fold = (geometry.size.height + insets.top + insets.bottom) / 2 - insets.top
    return VStack(spacing: 0) {
      lines(notes: false).frame(height: fold)
      Divider()
      VStack(spacing: 14) {
        Spacer()
        note(request.isRound ? "Signing covers this list and no other." : request.limits)
          .multilineTextAlignment(.center)
        HStack(spacing: 10) {
          refuseButton
          CapsuleButton(title: "Raw", symbol: "signature") { signing = true }
          signButton.frame(width: 220).disabled(!canSign)
        }
        Spacer()
      }
      .padding(20)
      .frame(maxWidth: .infinity)
      .background(Palette.ground)
    }
  }

  private var refuseButton: some View {
    CapsuleButton(title: "Refuse", symbol: "xmark") { refusing = request }
      .disabled(answering)
  }

  private var signButton: some View {
    CapsuleButton(
      title: Round.buttonTitle(verb, PhoneKey.biometry), symbol: symbol, prominent: true,
      action: sign)
  }

  /// "Sign" for a round, "Approve" for an action that shows content, as the
  /// mockup's two screens name their buttons.
  private var verb: String { request.isRound ? "Sign" : "Approve" }

  private var symbol: String { PhoneKey.biometry.symbol }

  /// Whether an answer to this round is on its way.
  private var answering: Bool { requests.sending.contains(request.id) }

  /// Signs the round's statement, which is the effect's approval like any
  /// other request's. The inbox closes this screen once the round leaves it.
  private func sign() {
    Task {
      do {
        try await requests.approve(request)
      } catch  where PhoneKey.isCancel(error) {
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

/// One item: its kind and place, its line with the labels in bold, and the
/// board, path, digest, question's path and other fields behind Details.
struct ItemCard: View {
  let item: Round.Item
  @State private var details = false

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(item.kind.uppercased())
        .font(.caption.weight(.semibold))
        .kerning(0.2)
        .foregroundStyle(Palette.secondary)
      Text(line).font(.system(size: 16)).foregroundStyle(Palette.text).textSelection(.enabled)
      Button {
        withAnimation { details.toggle() }
      } label: {
        HStack(spacing: 4) {
          Text("Details")
          Image(systemName: "chevron.right").rotationEffect(.degrees(details ? 90 : 0))
        }
        .font(.subheadline)
        .foregroundStyle(Palette.action)
      }
      .buttonStyle(.plain)
      if details {
        VStack(alignment: .leading, spacing: 6) {
          ForEach(Array(item.details.enumerated()), id: \.offset) { _, field in
            detail(field.key, field.value)
          }
        }
      }
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Palette.row, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
  }

  /// The line exactly as signed, with each label in bold.
  private var line: AttributedString {
    item.parts.reduce(into: AttributedString()) { text, part in
      var run = AttributedString(part.text)
      if part.isLabel { run.font = .system(size: 16, weight: .semibold) }
      text += run
    }
  }

  /// One row of Details. `Round.Item.details` has already escaped the value
  /// as the statement shows it, so it is drawn as it is.
  private func detail(_ name: String, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: 1) {
      Text(name).font(.caption).foregroundStyle(Palette.secondary)
      Text(value).font(.footnote.monospaced()).textSelection(.enabled)
    }
  }
}

/// Keeps the edge swipe that pops this screen, which SwiftUI turns off
/// when a screen hides its back button or its navigation bar. It takes the
/// navigation controller's pop gesture while the screen is on top, lets it
/// begin only when there is a screen to go back to, and hands it back to
/// its earlier delegate when the screen goes. It relies on UIKit's
/// `interactivePopGestureRecognizer`; a SwiftUI way to keep the swipe with a
/// custom back button would replace it.
struct SwipeBack: UIViewControllerRepresentable {
  func makeUIViewController(context: Context) -> Controller { Controller() }
  func updateUIViewController(_ controller: Controller, context: Context) {}

  final class Controller: UIViewController, UIGestureRecognizerDelegate {
    private weak var earlier: (any UIGestureRecognizerDelegate)?
    private weak var gesture: UIGestureRecognizer?

    override func viewDidAppear(_ animated: Bool) {
      super.viewDidAppear(animated)
      guard let pop = navigationController?.interactivePopGestureRecognizer, gesture == nil
      else { return }
      earlier = pop.delegate
      gesture = pop
      pop.delegate = self
      pop.isEnabled = true
    }

    override func viewWillDisappear(_ animated: Bool) {
      super.viewWillDisappear(animated)
      gesture?.delegate = earlier
      gesture = nil
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
      (navigationController?.viewControllers.count ?? 0) > 1
    }
  }
}

/// A capsule button with a symbol and a title: white with a shadow, or blue
/// and filling its space when prominent.
struct CapsuleButton: View {
  let title: String
  let symbol: String
  var prominent = false
  let action: () -> Void
  @Environment(\.isEnabled) private var enabled

  var body: some View {
    Button(action: action) {
      HStack(spacing: 6) {
        Image(systemName: symbol)
        Text(title).lineLimit(1).minimumScaleFactor(0.75)
      }
      .font(.system(size: 17, weight: .semibold))
      .foregroundStyle(prominent ? Color.white : Color.primary)
      .padding(.horizontal, 18)
      .frame(minHeight: 48)
      .frame(maxWidth: prominent ? .infinity : nil)
      .background(
        Capsule().fill(prominent ? Palette.action : Palette.row)
          .shadow(color: .black.opacity(0.14), radius: 3, y: 1)
      )
      .opacity(enabled ? 1 : 0.4)
    }
    .buttonStyle(.plain)
  }
}

#Preview("Round") {
  NavigationStack {
    RoundView(request: PreviewRequests.round, requests: PhoneRequests(preview: []))
  }
}
#Preview("Unreadable round") {
  NavigationStack {
    RoundView(request: PreviewRequests.unreadableRound, requests: PhoneRequests(preview: []))
  }
}
