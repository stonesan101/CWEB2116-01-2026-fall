"""Validation loop and metrics."""
import torch
from sklearn.metrics import accuracy_score, classification_report, confusion_matrix


@torch.no_grad()
def validate(model, loader, criterion, device, class_names=None):
    model.eval()
    total_loss, n = 0.0, 0
    y_true, y_pred = [], []
    for x, y in loader:
        x, y = x.to(device), y.to(device)
        out = model(x)
        total_loss += criterion(out, y).item() * x.size(0)
        n += x.size(0)
        y_true += y.cpu().tolist()
        y_pred += out.argmax(1).cpu().tolist()
    result = {"loss": total_loss / n, "accuracy": accuracy_score(y_true, y_pred)}
    if class_names:
        labels = list(range(len(class_names)))
        result["per_class_report"] = classification_report(
            y_true, y_pred, labels=labels, target_names=class_names,
            output_dict=True, zero_division=0)
        result["confusion_matrix"] = confusion_matrix(y_true, y_pred, labels=labels).tolist()
    return result
