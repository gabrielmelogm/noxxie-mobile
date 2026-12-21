import UIKit

// As telas de vidro escondem a barra de navegação nativa para desenhar a sua.
// Sem a barra, o UIKit desliga o gesto de deslizar da borda esquerda para
// voltar. Aqui ele volta a valer em toda pilha de navegação do app, exceto na
// raiz (onde não há para onde voltar) e durante uma transição.

extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === interactivePopGestureRecognizer else { return true }
        return viewControllers.count > 1 && transitionCoordinator == nil
    }

}
