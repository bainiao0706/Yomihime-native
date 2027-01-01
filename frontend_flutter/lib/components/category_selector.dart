import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/components/components.dart';
import 'package:pica_comic/utils/translations.dart';

class CategorySelector extends StatefulWidget {
  final List<String> categories;
  final List<String> selectedCategories;
  final Function(List<String>) onCategoriesChanged;
  final String title;

  const CategorySelector({
    Key? key,
    required this.categories,
    required this.selectedCategories,
    required this.onCategoriesChanged,
    this.title = "分类",
  }) : super(key: key);

  @override
  State<CategorySelector> createState() => _CategorySelectorState();
}

class _CategorySelectorState extends State<CategorySelector> {
  bool _expanded = false;
  late List<String> _selectedCategories;

  @override
  void initState() {
    super.initState();
    _selectedCategories = List<String>.from(widget.selectedCategories);
  }

  @override
  void didUpdateWidget(covariant CategorySelector oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.selectedCategories, widget.selectedCategories)) {
      _selectedCategories = List<String>.from(widget.selectedCategories);
    }
  }
  
  void _toggleCategory(String category) {
    setState(() {
      if (_selectedCategories.contains(category)) {
        _selectedCategories.remove(category);
      } else {
        _selectedCategories.add(category);
      }
      widget.onCategoriesChanged(List<String>.from(_selectedCategories));
    });
  }

  void _selectAll() {
    setState(() {
      _selectedCategories
        ..clear()
        ..addAll(widget.categories);
      widget.onCategoriesChanged(List<String>.from(_selectedCategories));
    });
  }

  void _clearAll() {
    setState(() {
      _selectedCategories.clear();
      widget.onCategoriesChanged(List<String>.from(_selectedCategories));
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 标题和展开按钮
        Row(
          children: [
            Text(
              "${widget.title.tl} (${_selectedCategories.length}/${widget.categories.length})",
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const Spacer(),
            IconButton(
              icon: Icon(_expanded ? Icons.expand_less : Icons.expand_more),
              onPressed: () {
                setState(() {
                  _expanded = !_expanded;
                });
              },
            ),
          ],
        ),
        
        if (_expanded) ...[
          const SizedBox(height: 8),
          
          // 全选/取消全选按钮
          Row(
            children: [
              TextButton(
                onPressed: _selectAll,
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.primary,
                ),
                child: Text("全选".tl),
              ),
              TextButton(
                onPressed: _clearAll,
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.primary,
                ),
                child: Text("取消全选".tl),
              ),
            ],
          ),
          
          const SizedBox(height: 8),
          
          // 分类选择器
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: widget.categories.map<Widget>((category) {
              final isSelected = _selectedCategories.contains(category);
              return FilterChipFixedWidth(
                label: Text(category),
                selected: isSelected,
                onSelected: (selected) => _toggleCategory(category),
              );
            }).toList(),
          ),
          
          const SizedBox(height: 16),
          
          // 确定按钮
          Align(
            alignment: Alignment.centerRight,
            child: ElevatedButton(
              onPressed: () {
                setState(() {
                  _expanded = false;
                });
              },
              child: Text("确定".tl),
            ),
          ),
        ],
      ],
    );
  }
}

// 分类选择器对话框
class CategorySelectorDialog extends StatefulWidget {
  final List<String> categories;
  final List<String> initialSelectedCategories;
  final Function(List<String>) onCategoriesSelected;

  const CategorySelectorDialog({
    Key? key,
    required this.categories,
    required this.initialSelectedCategories,
    required this.onCategoriesSelected,
  }) : super(key: key);

  @override
  State<CategorySelectorDialog> createState() => _CategorySelectorDialogState();
}

class _CategorySelectorDialogState extends State<CategorySelectorDialog> {
  late List<String> _selectedCategories;

  @override
  void initState() {
    super.initState();
    _selectedCategories = List.from(widget.initialSelectedCategories);
  }
  
  @override
  void dispose() {
    // 确保在组件销毁时清理资源
    super.dispose();
  }

  void _toggleCategory(String category) {
    setState(() {
      if (_selectedCategories.contains(category)) {
        _selectedCategories.remove(category);
      } else {
        _selectedCategories.add(category);
      }
    });
  }

  void _selectAll() {
    setState(() {
      _selectedCategories.clear();
      _selectedCategories.addAll(widget.categories);
    });
  }

  void _clearAll() {
    setState(() {
      _selectedCategories.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return ContentDialog(
      title: "${"选择分类".tl} (${_selectedCategories.length}/${widget.categories.length})",
      content: SizedBox(
        //width: MediaQuery.of(context).size.width * 0.8,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 全选/取消全选按钮
            Row(
              children: [
                TextButton(
                  onPressed: _selectAll,
                  style: TextButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.primary,
                  ),
                  child: Text("全选".tl),
                ),
                TextButton(
                  onPressed: _clearAll,
                  style: TextButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.primary,
                  ),
                  child: Text("取消全选".tl),
                ),
              ],
            ),
            
            const SizedBox(height: 16),
            
            // 分类选择器
            SizedBox(
              height: MediaQuery.of(context).size.height * 0.6,
              child: SingleChildScrollView(
                child: Wrap(
                    spacing: 5,
                    runSpacing: 5,
                    children: widget.categories.map<Widget>((category) {
                       final isSelected = _selectedCategories.contains(category);
                       return FilterChipFixedWidth(
                         label: Text(category, style: const TextStyle(fontSize: 15)),
                         selected: isSelected,
                         onSelected: (selected) => _toggleCategory(category),
                       );
                     }).toList(),
                  ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        Button.outlined(
          onPressed: () {
            Navigator.of(context).pop();
          },
          child: Text("取消".tl),
        ),
        Button.filled(
          onPressed: () {
            widget.onCategoriesSelected(List<String>.from(_selectedCategories));
            Navigator.of(context).pop();
          },
          child: Text("确定".tl),
        ),
      ],
    );
  }
}
